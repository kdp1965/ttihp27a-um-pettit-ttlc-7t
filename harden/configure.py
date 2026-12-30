#!/usr/bin/env python3
"""configure.py [--design=DIR] [--overlay=FILE] - the LibreLane configuration for a harden
of a design on the 1x2 micro tile (DIR: its info.yaml, src/config.json and src/*.v; this
repository, .., by default), built the way tt-support-tools'
librelane_user_config does it for a micro tile:
DIR/src/config.json, then the tile's die, floorplan template and power grid (tech.py's
IHPCmos5lTech micro configuration, copied below, with the stripe pitch and offset for this
tile's size and rows), then recipe.json (this project's own variables, each with a "//"
saying why) if there is one, then the overlay (one trial's change), last wins.  Writes
config_merged.json.  The floorplan template is written by def_template_tall.py."""
import json
import os
import sys

import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import def_template_tall  # noqa: E402

ROOT = os.path.dirname(HERE)
TILE_SIZES = {"tall": [0, 0, def_template_tall.DIE_W / 1000, def_template_tall.DIE_H / 1000]}
# IHPCmos5lTech.micro_librelane_config (tt-support-tools a329b99): the micro tile routes up
# to Metal3; its horizontal Metal3 stripes are its power pins, crossed by the container's
# Metal4 stripes.  One pair of Metal2 stripes at each end of the core ties the Metal1 rails
# together; no standard cell can be placed under them.
MICRO = {
    "RT_MAX_LAYER": "Metal3",
    "PDN_MULTILAYER": True,
    "PDN_VERTICAL_LAYER": "Metal2",
    "PDN_VWIDTH": 1.2,
    "PDN_VSPACING": 0.72,
    "PDN_VPITCH": 76.8,
    "PDN_VOFFSET": 0.96,
    "PDN_HORIZONTAL_LAYER": "Metal3",
    "PDN_HWIDTH": 1.2,
    "PDN_HSPACING": 13.92,
    "PDN_HPITCH": 30.24,
    "PDN_HOFFSET": 7.56,
}
# This tile: the two Metal2 pairs sit at the quarter points of the core (pair centres 26.28
# and 73.08 um; the stripes at 25.32 / 27.24 and 72.12 / 74.04), not at its ends as on the
# micro tile: the Metal1 rails are fed from both, and no point of a rail is farther than a
# quarter of the core (23.4 um) from a pair, against 46.8 with the pairs at the ends; the
# Metal2 tracks under them are lost wherever they stand (Ken, 2026-12-30).  Runs up to p12
# and l8 had the micro tile's pair at the left (3.84 / 5.76) and one at the right edge
# (93.60 / 95.52; up to t4 and p9 3.24 um short of it).
# Metal4 is the tile's too (RT_MAX_LAYER), but for a lane over each pair of the container's
# Metal4 power stripes (def_template_tall.m4_lanes): routing obstructions the full height.
# The straps keep the micro tile's heights, 11.34 um from
# the die bottom and every 15.12 after, which on the 2.94 um seven-track margin row is an
# offset of 8.40 (7.56 + 3.78 - 2.94).  harden/tall_container.py expects exactly these.
# LibreLane makes the rows from the die and the margin multipliers (a DEF template gives it
# the pins; its ROW lines are not read: run t3 had the template's 46 rows of 195 sites and
# got 45 of 189), so the template's margins go in as multipliers too: the shuttle's six
# sites / one row on the 1x1 tile's own edges (left, bottom), none on the top and right.
CORE_W = (def_template_tall.DIE_W - def_template_tall.MARGIN_LEFT - def_template_tall.MARGIN_RIGHT) / 1000
TALL = {
    "RT_MAX_LAYER": "Metal4",
    "ROUTING_OBSTRUCTIONS": ["Metal4 %.2f 0 %.2f %.2f" % (x1 / 1000, x2 / 1000, def_template_tall.DIE_H / 1000)
                             for x1, x2 in def_template_tall.m4_lanes()],
    "PDN_VOFFSET": round(CORE_W / 4 - (MICRO["PDN_VWIDTH"] + MICRO["PDN_VSPACING"]) / 2, 2),
    "PDN_VPITCH": round(CORE_W / 2, 2),
    "PDN_HOFFSET": round(MICRO["PDN_HOFFSET"] + 3.78 - 2.94, 2),
    "LEFT_MARGIN_MULT": def_template_tall.MARGIN_LEFT // def_template_tall.SITE_W,
    "RIGHT_MARGIN_MULT": def_template_tall.MARGIN_RIGHT // def_template_tall.SITE_W,
    "BOTTOM_MARGIN_MULT": def_template_tall.MARGIN_BOTTOM // def_template_tall.SITE_H,
    "TOP_MARGIN_MULT": def_template_tall.MARGIN_TOP // def_template_tall.SITE_H,
}


def load_json(path):
    with open(path, encoding="utf8") as f:
        return {k: v for k, v in json.load(f).items() if not k.startswith("//")}


def main():
    design = next((a.split("=", 1)[1] for a in sys.argv if a.startswith("--design=")), ROOT)
    design = design if os.path.isabs(design) else os.path.abspath(os.path.join(HERE, design))
    src = os.path.join(design, "src")
    info = yaml.safe_load(open(os.path.join(design, "info.yaml")))["project"]
    tiles = info["tiles"]
    cfg = load_json(os.path.join(src, "config.json"))
    for k, v in cfg.items():
        if isinstance(v, str) and v.startswith("dir::"):
            cfg[k] = os.path.join(src, v[5:])
    cfg.update({
        "DESIGN_NAME": info["top_module"],
        "VERILOG_FILES": [os.path.join(src, s) for s in info["source_files"]],
        "DIE_AREA": TILE_SIZES[tiles],
        "FP_DEF_TEMPLATE": "dir::tt_block_%s_pgvdd_7t.def" % tiles,
        "VDD_PIN": "VPWR",
        "GND_PIN": "VGND",
    })
    cfg.update(MICRO)
    cfg.update(TALL)
    recipe = os.path.join(HERE, "recipe.json")
    if os.path.exists(recipe):
        cfg.update(load_json(recipe))
    overlay = next((a.split("=", 1)[1] for a in sys.argv if a.startswith("--overlay=")), None)
    if overlay:
        ov = load_json(overlay)
        odir = os.path.dirname(os.path.abspath(overlay))
        for k, v in ov.items():                 # dir:: in an overlay: next to the overlay
            if isinstance(v, str) and v.startswith("dir::"):
                ov[k] = os.path.join(odir, v[5:])
        cfg.update(ov)
    for k in [k for k in cfg if k.startswith("FP_PDN_") and k[3:] in cfg]:
        del cfg[k]
    BOOL_PREFIXES = ("RUN_", "ERROR_ON_", "LINTER_INCLUDE", "DESIGN_REPAIR_BUFFER", "MAGIC_DEF", "MAGIC_WRITE")
    BOOL_KEYS = ("GRT_ALLOW_CONGESTION", "FP_PDN_MULTILAYER", "PDN_MULTILAYER")
    for k, v in list(cfg.items()):
        if type(v) is int and v in (0, 1) and (k.startswith(BOOL_PREFIXES) or k in BOOL_KEYS):
            cfg[k] = bool(v)
    rows, sites = def_template_tall.write(os.path.join(HERE, "tt_block_%s_pgvdd_7t.def" % tiles))
    out = os.path.join(HERE, "config_merged.json")
    with open(out, "w", encoding="utf8") as f:
        json.dump(cfg, f, indent=2)
    print("%s: %s of %s, tile %s (%d rows of %d CoreSite7T sites)%s" % (
        out, info["top_module"], design, tiles, rows, sites, ", overlay %s" % overlay if overlay else ""))


if __name__ == "__main__":
    main()
