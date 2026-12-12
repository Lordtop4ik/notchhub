"""Read one NotchHub export, resolving app addresses against the matching local dSYM."""
import argparse
import json
import os
import subprocess
import sys
import uuid
from pathlib import Path


def describe(event):
    images = event.get("debug_meta", {}).get("images", [])
    print(event["release"], event["dist"], event["contexts"])
    print(" → ".join(c["message"] for c in event["breadcrumbs"]["values"]))
    for error in event["exception"]["values"]:
        print(error["type"])
        for frame in error["stacktrace"]["frames"]:
            if "instruction_addr" not in frame:
                print(f"{frame['module']}.{frame['function']} +{frame['lineno']}")
                continue
            pc = int(frame["instruction_addr"], 16)
            for image in images:
                base = int(image["image_addr"], 16)
                if not base <= pc < base + image["image_size"]:
                    continue
                identifier = str(uuid.UUID(image["debug_id"])).upper()
                symbols = Path(__file__).resolve().parents[1] / "dist/symbols" / identifier
                dwarf = symbols / "NotchHub.dSYM/Contents/Resources/DWARF/NotchHub"
                if frame["in_app"] and dwarf.is_file() and sys.platform == "darwin":
                    print(subprocess.check_output(["atos", "-o", str(dwarf), "-l", hex(base), hex(pc)],
                                                  text=True).strip())
                else:
                    print(frame["package"], identifier, "+", hex(pc - base))
                break


if __name__ == "__main__":
    folder = (Path.home() / "Library/Application Support/NotchHub/Reports" if sys.platform == "darwin"
              else Path(os.getenv("XDG_DATA_HOME", Path.home() / ".local/share")) / "notchhub/reports")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", nargs="?", type=Path)
    args = parser.parse_args()
    path = args.report or max(folder.glob("*.json"), key=lambda f: f.stat().st_mtime, default=None)
    if not path:
        parser.error("No local NotchHub crash reports")
    print(path.stem)
    describe(json.loads(path.read_text()))
