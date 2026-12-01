"""Build the CurseForge zip: dist/NumberGoUp-<version>.zip with the
NumberGoUp folder at the root, ready to upload.

    python tools/build.py
"""
import os
import re
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON = "NumberGoUp"
SRC = os.path.join(ROOT, ADDON)
TOC = os.path.join(SRC, ADDON + ".toc")


def main():
    toc = open(TOC, encoding="utf-8").read()
    m = re.search(r"^## Version:\s*(\S+)", toc, re.M)
    if not m:
        sys.exit("no ## Version in " + TOC)
    version = m.group(1)

    # every file the toc lists must exist, and nothing else ships but the toc
    listed = [l.strip() for l in toc.splitlines() if l.strip() and not l.startswith("#")]
    missing = [f for f in listed if not os.path.isfile(os.path.join(SRC, f))]
    if missing:
        sys.exit("toc lists missing files: " + ", ".join(missing))
    files = [ADDON + ".toc"] + listed

    os.makedirs(os.path.join(ROOT, "dist"), exist_ok=True)
    out = os.path.join(ROOT, "dist", f"{ADDON}-{version}.zip")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for f in files:
            data = open(os.path.join(SRC, f), "rb").read().replace(b"\r\n", b"\n")
            info = zipfile.ZipInfo(f"{ADDON}/{f}", date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, data)
    print(out)
    for f in files:
        print("  " + ADDON + "/" + f)


if __name__ == "__main__":
    main()
