#!/usr/bin/env python3
"""Build dist/DESniper-<version>.zip from the DESniper folder.

The version comes from DESniper/DESniper.toc; Core.lua (ns.version) and the
first line of DESniper/README.txt must say the same.
Usage, from the repository root: python3 tools/package.py
"""
import pathlib
import re
import sys
import zipfile

root = pathlib.Path(__file__).resolve().parent.parent
addon = root / "DESniper"

toc = (addon / "DESniper.toc").read_text(encoding="utf-8")
match = re.search(r"^## Version:\s*(\S+)", toc, re.M)
if not match:
    sys.exit("No '## Version:' line in DESniper/DESniper.toc")
version = match.group(1)

core = (addon / "Core.lua").read_text(encoding="utf-8")
if f'ns.version = "{version}"' not in core:
    sys.exit(f"Core.lua does not set ns.version to {version}")
readme_title = (addon / "README.txt").read_text(encoding="utf-8").splitlines()[0]
if f"DE Sniper {version}" not in readme_title:
    sys.exit(f"DESniper/README.txt starts with '{readme_title}', not 'DE Sniper {version}'")

dist = root / "dist"
dist.mkdir(exist_ok=True)
out = dist / f"DESniper-{version}.zip"
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for path in sorted(addon.rglob("*")):
        if path.is_file():
            z.write(path, path.relative_to(root).as_posix())
print(out.relative_to(root))
