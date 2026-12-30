#!/usr/bin/env python3
"""The 1x2 micro tile's DEF template: a micro tile two slots high and 10 um wider, on the
seven-track rows, with the micro tile's 18 pins on its right edge in the upper half and
seven bidirectional pins (in, out, oe) on its top edge.

    python3 def_template_tall.py tt_block_tall_pgvdd_7t.def

Geometry (harden/tall_container.py reads this file for the pins, as the shuttle's tools
read tt_block_micro_pgvdd.def):

  die          96.48 x 141.12 um  (86.40 + 10.08 = 21 more sites; 48 seven-track rows: the
               container's top strip keeps one of its three rows above the tile - with the
               top-edge jumpers the slot box ends at 143.27, and the container's cut-rows
               step (by overlap with the 1.8 um halo, harden/flow.py) cuts rows 36 and 37
               over it; the 138.18 tile of runs t1-t5, p1-p12 and l1-l8 ended at 140.33
               and left two)
  rows         CoreSite7T 0.48 x 2.94, with margins only on the edges that are the 1x1
               tile's own (six sites on the left, one row at the bottom: the shuttle's, as
               the micro template's); none on the top and right, where the container's halo
               keeps 1.8 um free: 47 rows of 195 sites (core 93.60 x 138.18)
  right pins   clk, rst_n, ui_in[7:0], uo_out[7:0] on Metal3 at the micro template's
               pitch (3.78) from 69.30, facing the upper right slot's
  top pins     uio_in[6:0], uio_out[6:0], uio_oe[6:0] on Metal3 at the top edge, in three
               groups of seven (pitch 2.40) between the container's Metal4 power stripes
               (x 11.8-18.0, 41.8-48.0, 71.8-78.0): the container routes to them from the
               strip above. uio[6] is the QSPI Pmod's first PSRAM select: the container's
               select is uio[7] alone since the 141.12 tile
  Metal4       the tile's, but for a lane over each pair of the container's stripes
               (m4_lanes: the pair plus M4_LANE_MARGIN on both sides), which configure.py
               makes routing obstructions; the top pins' Metal4 jumpers sit between them
"""
import sys

UNITS = 1000
DIE_W, DIE_H = 96480, 141120
SITE, SITE_W, SITE_H = "CoreSite7T", 480, 2940
# the shuttle's margins on the 1x1 tile's own edges (left, bottom), none inside the container
MARGIN_LEFT, MARGIN_RIGHT, MARGIN_BOTTOM, MARGIN_TOP = 6 * SITE_W, 0, SITE_H, 0
# the micro template's pins: PLACED (85900, 2100 + 3780 k), the box (-500 -150) (500 150)
MICRO_PIN_X, MICRO_PIN_Y0, MICRO_PIN_PITCH = 85900, 2100, 3780
RIGHT_PIN_Y0 = 69300  # the band 69.30-133.56, facing the upper right slot's 71.94-136.20
RIGHT_PINS = ["clk", "rst_n"] + ["ui_in[%d]" % i for i in range(8)] + ["uo_out[%d]" % i for i in range(8)]
RIGHT_INPUT = lambda n: not n.startswith("uo_out")
# the top pins: x on the 0.48 track grid, seven per group, groups clear of the Metal4 stripes
UIO = 7
TOP_GROUPS = {"uio_in": 21120, "uio_out": 51360, "uio_oe": 79680}
TOP_PITCH = 2400
TOP_PIN_Y = DIE_H - 500
# The container's Metal4 power stripes cross the tile: pdngen there draws pairs of 2.1 um
# stripes centred at 12.88 and 16.98 um, every 30 um (measured in the container's run c7).
# The tile routes on Metal4 everywhere but in a lane over each pair, M4_LANE_MARGIN wider
# than the pair on both sides (configure.py makes the lanes ROUTING_OBSTRUCTIONS; M4.b's
# spacing to a 2.1 um stripe is 0.24).
M4_STRIPE_CENTRES, M4_STRIPE_PITCH, M4_STRIPE_W, M4_LANE_MARGIN = (12880, 16980), 30000, 2100, 600


def m4_lanes():
    """(x1, x2) of every Metal4 lane left to the container's stripes, in DEF units"""
    out, k = [], 0
    while True:
        x1 = M4_STRIPE_CENTRES[0] + k * M4_STRIPE_PITCH - M4_STRIPE_W // 2 - M4_LANE_MARGIN
        if x1 >= DIE_W:
            return out
        out.append((x1, M4_STRIPE_CENTRES[1] + k * M4_STRIPE_PITCH + M4_STRIPE_W // 2 + M4_LANE_MARGIN))
        k += 1


def pins():
    """(name, direction, x, y, box) of every pin, the micro tile's 18 then the uio 21"""
    out = []
    for k, name in enumerate(RIGHT_PINS):
        out.append((name, "INPUT" if RIGHT_INPUT(name) else "OUTPUT",
                    MICRO_PIN_X + DIE_W - 86400, RIGHT_PIN_Y0 + k * MICRO_PIN_PITCH, (-500, -150, 500, 150)))
    for bus, x0 in TOP_GROUPS.items():
        for i in range(UIO):
            out.append(("%s[%d]" % (bus, i), "INPUT" if bus == "uio_in" else "OUTPUT",
                        x0 + i * TOP_PITCH, TOP_PIN_Y, (-150, -500, 150, 500)))
    return out


def rows():
    out = []
    sites = (DIE_W - MARGIN_LEFT - MARGIN_RIGHT) // SITE_W
    y, n = MARGIN_BOTTOM, 0
    while y + SITE_H <= DIE_H - MARGIN_TOP:
        out.append("ROW ROW_%d %s %d %d %s DO %d BY 1 STEP %d 0 ;" % (n, SITE, MARGIN_LEFT, y, "N" if n % 2 == 0 else "FS", sites, SITE_W))
        y += SITE_H
        n += 1
    return out, sites


def text():
    row_lines, sites = rows()
    lines = ["VERSION 5.8 ;", 'DIVIDERCHAR "/" ;', 'BUSBITCHARS "[]" ;', "DESIGN tt_um_template ;",
             "UNITS DISTANCE MICRONS %d ;" % UNITS, "DIEAREA ( 0 0 ) ( %d %d ) ;" % (DIE_W, DIE_H)]
    lines += row_lines
    for layer in ("Metal1", "Metal2", "Metal3", "Metal4"):
        lines.append("TRACKS X 480 DO %d STEP 480 LAYER %s ;" % (DIE_W // 480 - (1 if DIE_W % 480 == 0 else 0), layer))
        lines.append("TRACKS Y 420 DO %d STEP 420 LAYER %s ;" % (DIE_H // 420 - (1 if DIE_H % 420 == 0 else 0), layer))
    lines.append("TRACKS X 1640 DO %d STEP 2280 LAYER TopMetal1 ;" % ((DIE_W - 1640) // 2280 + 1))
    lines.append("TRACKS Y 1640 DO %d STEP 2280 LAYER TopMetal1 ;" % ((DIE_H - 1640) // 2280 + 1))
    lines += ["COMPONENTS 0 ;", "END COMPONENTS"]
    p = pins()
    lines.append("PINS %d ;" % len(p))
    for name, direction, x, y, (x1, y1, x2, y2) in p:
        lines += ["    - %s + NET %s + DIRECTION %s + USE SIGNAL" % (name, name, direction),
                  "      + PORT",
                  "        + LAYER Metal3 ( %d %d ) ( %d %d )" % (x1, y1, x2, y2),
                  "        + PLACED ( %d %d ) N ;" % (x, y)]
    lines += ["END PINS", "SPECIALNETS 2 ;", "    - VGND + USE GROUND ;", "    - VPWR + USE POWER ;", "END SPECIALNETS"]
    lines.append("NETS %d ;" % len(p))
    lines += ["    - %s ( PIN %s ) + USE SIGNAL ;" % (name, name) for name, *_ in p]
    lines += ["END NETS", "END DESIGN", ""]
    return "\n".join(lines), len(row_lines), sites


def write(out):
    t, n, sites = text()
    open(out, "w").write(t)
    return n, sites


if __name__ == "__main__":
    n, sites = write(sys.argv[1])
    print("%s: %d rows of %d %s sites, %d pins" % (sys.argv[1], n, sites, SITE, len(pins())))
