# SPDX-License-Identifier: Apache-2.0
"""pdk/: the ciel IHP PDK with Michael Bell's sg13cmos5l7t library overlaid.

Every entry of the PDK is a symlink into the ciel install except the directories
that hold the library: libs.ref/sg13cmos5l7t and libs.tech/librelane/sg13cmos5l7t
come out of lib/sg13cmos5l7t/sg13cmos5l7t.tar.gz (the layout of the library's own
scripts/stage-pdk.py). LibreLane then runs with --manual-pdk --pdk-root pdk
--pdk ihp-sg13cmos5l --scl sg13cmos5l7t.
"""
import argparse
import os
import shutil
import tarfile
from pathlib import Path

SCL = "sg13cmos5l7t"
PDK = "ihp-sg13cmos5l"
ROOT = Path(__file__).resolve().parents[1]


def link(source, destination):
    if destination.is_symlink() or destination.exists():
        if destination.is_dir() and not destination.is_symlink():
            shutil.rmtree(destination)
        else:
            destination.unlink()
    destination.symlink_to(source)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pdk-root", type=Path, default=Path(os.environ.get("PDK_ROOT", Path.home() / "projects/fossi")),
                    help="where ciel installed the IHP PDK: <root>/ciel/ihp-sg13/versions/<revision>/ or <root>/ihp-sg13cmos5l")
    ap.add_argument("--lib", type=Path, default=ROOT / "lib" / SCL)
    ap.add_argument("--out", type=Path, default=ROOT / "pdk")
    a = ap.parse_args()
    revision = (a.lib / "PDK_REVISION").read_text().strip()
    source = a.pdk_root / "ciel/ihp-sg13/versions" / revision / PDK
    if not source.is_dir():
        source = (a.pdk_root / PDK).resolve()
    if not (source / "libs.tech/librelane/config.tcl").is_file():
        raise SystemExit(f"no IHP PDK under {a.pdk_root} (revision {revision[:7]})")
    out = a.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    link(source.parent / "ihp-sg13g2", out / "ihp-sg13g2")
    process = out / PDK
    for relative, custom in [
        (Path(), {"libs.ref", "libs.tech"}),
        (Path("libs.ref"), {SCL}),
        (Path("libs.tech"), {"librelane"}),
        (Path("libs.tech/librelane"), {SCL}),
    ]:
        (process / relative).mkdir(parents=True, exist_ok=True)
        for entry in (source / relative).iterdir():
            if entry.name not in custom:
                link(entry, process / relative / entry.name)
    for d in (process / "libs.ref" / SCL, process / "libs.tech/librelane" / SCL):
        if d.exists():
            shutil.rmtree(d)
    with tarfile.open(a.lib / f"{SCL}.tar.gz") as t:
        t.extractall(out, filter="data")
    cells = sorted(p.stem for p in (process / "libs.ref" / SCL / "gds").glob(f"{SCL}_*.gds"))
    print(f"{out}: {PDK} at {revision[:7]} + {SCL} ({len(cells)} cells)")


if __name__ == "__main__":
    main()
