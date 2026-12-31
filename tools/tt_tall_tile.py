#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""tt_tall_tile.py TT_DIR - teach a checkout of tt-support-tools the `tall` tile.

The tools validate info.yaml's `tiles` against tech/<pdk>/tile_sizes.yaml, the shuttle's
tile sizes, and reject any other value.  This design's tile is the 1x2 micro tile of the
7T projects container (ttihp27a-um-pettit-7t-projects), `tall`: 96.48 x 141.12 um, the
size harden/def_template_tall.py draws.  The docs workflow runs this before tt_tool.py
--check-docs / --create-pdf; it adds the entry once (a second run changes nothing).
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "harden"))
import def_template_tall  # noqa: E402  (DIE_W, DIE_H in nm)

PDK = "ihp-sg13cmos5l"
ENTRY = "tall: \"0 0 %.2f %.2f\"\n" % (def_template_tall.DIE_W / 1000, def_template_tall.DIE_H / 1000)

path = os.path.join(sys.argv[1], "tech", PDK, "tile_sizes.yaml")
with open(path) as f:
    text = f.read()
if "tall:" in text:
    print("%s: tall is there" % path)
else:
    with open(path, "a") as f:
        f.write(("" if text.endswith("\n") else "\n") + ENTRY)
    print("%s: %s" % (path, ENTRY.strip()))
