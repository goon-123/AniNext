#!/usr/bin/env python3
"""Prints the texts the compiler found for translation (needs SWIFT_EMIT_LOC_STRINGS=YES).

list-texts.py <build folder> writes them into the log, packed into short lines.
list-texts.py --read <job log> <out.json> turns that log back into
[{"file", "line", "column", "key", "table"}], in the order of the source.
"""
import base64
import json
import pathlib
import re
import sys
import zlib


def collect(folder):
    found = {}
    for path in pathlib.Path(folder).rglob("*.stringsdata"):
        data = json.loads(path.read_text())
        source = data.get("source", path.stem)
        source = source[source.find("/App/") + 1:] if "/App/" in source else source[source.find("/Sources/") + 1:]
        for table, rows in data.get("tables", {}).items():
            for row in rows:
                place = row.get("location", {})
                item = (source, place.get("startingLine", 0), place.get("startingColumn", 0), row["key"], table)
                found[item] = None
    return [dict(zip(("file", "line", "column", "key", "table"), item)) for item in sorted(found)]


def main():
    if sys.argv[1] == "--read":
        parts = re.findall(r"TEXTS (\d+) (\S+)", pathlib.Path(sys.argv[2]).read_text(errors="replace"))
        packed = "".join(part for _, part in sorted(parts, key=lambda p: int(p[0])))
        rows = json.loads(zlib.decompress(base64.b64decode(packed)))
        pathlib.Path(sys.argv[3]).write_text(json.dumps(rows, ensure_ascii=False, indent=0))
        print(len(rows), "places,", len({row["key"] for row in rows}), "texts")
        return
    rows = collect(sys.argv[1])
    if not rows:
        sys.exit("The compiler listed no texts")
    packed = base64.b64encode(zlib.compress(json.dumps(rows, ensure_ascii=False).encode(), 9)).decode()
    for number, start in enumerate(range(0, len(packed), 4000)):
        print("TEXTS", number, packed[start:start + 4000])
    print(len(rows), "places")


main()
