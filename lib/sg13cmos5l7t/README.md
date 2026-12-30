# sg13cmos5l7t

Michael Bell's seven-track standard cell library for IHP sg13cmos5l,
https://github.com/MichaelBell/ihp-cmos5l-7t, as its Build SCL workflow
published it: run 52388787415 of 2026-12-28 on commit dfe7eb1 (LEF, GDS,
Verilog, SPICE, CDL, the three Liberty corners and the LibreLane SCL
configuration), Apache-2.0 (LICENSE). PDK_REVISION is the IHP Open PDK
commit it was built against, the one ciel installs for the ttihp27a shuttle.

`make pdk` at the top level unpacks it over a tree of symlinks to that PDK
(pdk/, git-ignored), which the flow uses with `--manual-pdk --scl sg13cmos5l7t`.
