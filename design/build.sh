#!/bin/sh
# SVG screens -> one editable FigCraft file + a PNG preview.
set -e
cd "$(dirname "$0")"
python3 make_mockups.py
python3 - <<'PY'
import json, pathlib
here = pathlib.Path(".").resolve()
steps = []
for i, f in enumerate(sorted((here / "svg").glob("*.svg"))):
    steps.append({"command": "file.import", "params": {"path": str(f), "x": i * 450, "y": 0}})
pathlib.Path("import.json").write_text(json.dumps(steps))
PY
figcraft-cli run import.json --out CopyCatSSD.figcraft --automation-read-root "$PWD" --automation-read-root "$PWD/.." --automation-write-root "$PWD" | tail -4
figcraft-cli render CopyCatSSD.figcraft --out preview.png --scale 1.5 --automation-read-root "$PWD" --automation-write-root "$PWD"
