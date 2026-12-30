#!/bin/sh
# The sizing synthesis: Yosys with the 7T liberty (plain synth + abc -liberty, about 6%
# heavier than the tall tile's recipe with the ABC area script).  Run inside the LibreLane
# nix shell:  nix-shell ~/projects/tiny_tapeout/librelane-3.1.0rc1/shell.nix --run ./synth.sh
# Writes <top>.stat and <top>.log here (ignored by git).
HERE=$(cd "$(dirname "$0")" && pwd); SRC=$HERE/../src
LISA=${LISA:-$HOME/projects/lisa/ttsky26d-um-lisa-ttlc/src}
LIB=$HERE/../../pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l7t/lib/sg13cmos5l7t_nom_typ_1p20V_25C.lib
run() {   # run TOP FILES...
  top=$1; shift
  yosys -q -l "$HERE/$top.log" -p "read_verilog -sv $*; hierarchy -top $top; synth -top $top -flatten; opt_clean -purge; dfflibmap -liberty $LIB; abc -liberty $LIB; opt_clean -purge; tee -o $HERE/$top.stat stat -liberty $LIB" > /dev/null 2>&1 || echo "$top FAILED (see $top.log)"
  printf "%-26s" "$top"; grep "Chip area" "$HERE/$top.stat" | awk '{printf "area %7.0f um2 | ", $NF}'; grep "sg13cmos5l7t_df" "$HERE/$top.stat" | awk '{s+=$1} END {printf "flops %d | ", s}'; grep -E "cells$" "$HERE/$top.stat" | head -1 | awk '{print "cells", $1}'
}
run ttlc_sfetch $SRC/ttlc_sfetch.v
run ttlc_io_lite $SRC/ttlc_io_lite.v
run ttlc_scan1 $SRC/ttlc_scan1.v
run mc14500b $SRC/mc14500b.v
run tt_um_pettit_ttlc_lite $SRC/mc14500b.v $SRC/ttlc_sfetch.v $SRC/ttlc_io_lite.v $SRC/ttlc_scan1.v $SRC/tt_um_pettit_ttlc_lite.v
