#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""ttlc_asm.py PROGRAM.asm [-o IMAGE.bin] [-l LISTING] - the TTLC-lite's assembler.

One MC14500B instruction per 16-bit word, {hi[3:0], address[7:0], opcode[3:0]}, big-endian
in the image (the fetch takes the first nibble of a word from the high nibble of the lower
byte).  A JMP takes two words: {0x00, 0xC} and the target's word address.  Lines:
"[label:] OPCODE [operand] [; comment]"; operands are a number (the 12 bits {hi, address}),
a label (JMP) or a symbol of the I/O map (OUT0-15, IN0-15, S0-31, P0-7, RR, ZERO, ONE,
D0-3: the direct flops on uo[6:3], read back; in the DIRECT_FLOPS=0 variant S0-S3 drive
those pins and D0-3 read 0; PG and XIO, the page bits) or of the PSRAM, M0-M2047: bit n
is address 0x80 | (n & 0x7F) with hi = n >> 7, a byte of the Pmod's first PSRAM, on the
page PG selects.  X0-X2047 are the same addresses under another name, for the bits of the
external I/O device the accesses reach while XIO is set.
"""
import re
import struct
import sys

OPS = {"NOPO": 0, "LD": 1, "LDC": 2, "AND": 3, "ANDC": 4, "OR": 5, "ORC": 6, "XNOR": 7,
       "STO": 8, "STOC": 9, "IEN": 10, "OEN": 11, "JMP": 12, "RTN": 13, "SKZ": 14, "NOPF": 15}
SYMBOLS = {"RR": 0x48, "ZERO": 0x49, "ONE": 0x4A, "PG": 0x50, "XIO": 0x51}
SYMBOLS.update({"OUT%d" % i: i for i in range(16)})
SYMBOLS.update({"IN%d" % i: 0x10 + i for i in range(16)})
SYMBOLS.update({"S%d" % i: 0x20 + i for i in range(32)})
SYMBOLS.update({"P%d" % i: 0x40 + i for i in range(8)})
SYMBOLS.update({"D%d" % i: 0x60 + i for i in range(4)})
SYMBOLS.update({"M%d" % i: ((i >> 7) << 8) | 0x80 | (i & 0x7F) for i in range(2048)})
SYMBOLS.update({"X%d" % i: ((i >> 7) << 8) | 0x80 | (i & 0x7F) for i in range(2048)})


def assemble(text):
    """-> (words, listing lines)"""
    lines, labels, pc = [], {}, 0
    for n, raw in enumerate(text.splitlines(), 1):
        line = raw.split(";")[0].strip()
        if not line:
            continue
        m = re.match(r"(?:(\w+):)?\s*(\w+)?\s*(\S+)?$", line)
        if not m:
            raise SyntaxError("line %d: %s" % (n, raw))
        label, op, arg = m.groups()
        if label:
            labels[label] = pc
        if op:
            op = op.upper()
            if op not in OPS:
                raise SyntaxError("line %d: unknown opcode %s" % (n, op))
            lines.append((n, pc, op, arg, raw))
            pc += 2 if op == "JMP" else 1
    words, listing = [], []
    for n, pc, op, arg, raw in lines:
        if op == "JMP":
            if arg is None:
                raise SyntaxError("line %d: JMP needs a target" % n)
            tgt = labels[arg] if arg in labels else int(arg, 0)
            words += [OPS[op], tgt & 0xFFFF]
            listing.append("%04x: %04x %04x  %s" % (pc, OPS[op], tgt, raw.rstrip()))
        else:
            addr = 0
            if arg is not None:
                addr = SYMBOLS[arg.upper()] if arg.upper() in SYMBOLS else int(arg, 0)
            w = ((addr & 0xF00) << 4) | ((addr & 0xFF) << 4) | OPS[op]
            words.append(w)
            listing.append("%04x: %04x       %s" % (pc, w, raw.rstrip()))
    return words, listing


def image(words):
    return b"".join(struct.pack(">H", w) for w in words)


if __name__ == "__main__":
    args = sys.argv[1:]
    out = lst = None
    if "-o" in args:
        i = args.index("-o"); out = args[i + 1]; del args[i:i + 2]
    if "-l" in args:
        i = args.index("-l"); lst = args[i + 1]; del args[i:i + 2]
    src = args[0]
    words, listing = assemble(open(src).read())
    if out:
        open(out, "wb").write(image(words))
    if lst:
        open(lst, "w").write("\n".join(listing) + "\n")
    else:
        print("\n".join(listing))
    print("%d words" % len(words), file=sys.stderr)
