#!/usr/bin/env python3
"""Run saved Gaia ADQL queries against the ESA archive (stdlib only, so it runs anywhere).

usage: python3 scripts/gaia_fetch.py queries/gaia data/gaia
Each <name>.adql becomes <name>.csv.gz; existing outputs are skipped. Prints row counts.
"""
import gzip
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

TAP = "https://gea.esac.esa.int/tap-server/tap/sync"


def run(q: str) -> bytes:
    body = urllib.parse.urlencode({"REQUEST": "doQuery", "LANG": "ADQL", "FORMAT": "csv", "QUERY": q}).encode()
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(TAP, data=body), timeout=600) as r:
                return r.read()
        except Exception as e:  # noqa: BLE001
            print(f"  retry {attempt + 1}: {e}", file=sys.stderr)
            time.sleep(5 * 2 ** attempt)
    raise SystemExit("query failed")


def main() -> None:
    qdir, out = Path(sys.argv[1]), Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    total = 0
    for f in sorted(qdir.glob("*.adql")):
        dst = out / (f.stem + ".csv.gz")
        if not dst.exists():
            data = run(f.read_text())
            with gzip.GzipFile(dst, "wb", mtime=0) as g:
                g.write(data)
        with gzip.open(dst, "rt") as g:
            n = sum(1 for _ in g) - 1
        total += n
        print(f"{f.stem}\t{n}")
    print(f"total\t{total}")


if __name__ == "__main__":
    main()
