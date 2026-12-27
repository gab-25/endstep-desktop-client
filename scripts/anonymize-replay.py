#!/usr/bin/env python3
"""Anonimizza un replay Endstep (gzip JSON Lines): uso `python3 -I anonymize-replay.py <in> <out>`.

Ogni nome in header.players[].name diventa "Player A", "Player B", ... in ordine di seat,
in qualsiasi stringa del file (sostituzione di sottostringa, nomi più lunghi per primi).
"""
import gzip
import json
import sys


def main() -> int:
    if len(sys.argv) != 3:
        print("uso: anonymize-replay.py <in> <out>", file=sys.stderr)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    with gzip.open(src, "rt", encoding="utf-8") as f:
        lines = [ln for ln in f.read().split("\n") if ln.strip()]
    header = json.loads(lines[0])
    if header.get("format") != "endstep-replay":
        print("non è un replay endstep", file=sys.stderr)
        return 1
    players = sorted(header["players"], key=lambda p: p["seat"])
    mapping = {}
    for i, p in enumerate(players):
        if p.get("name"):
            mapping[p["name"]] = "Player " + chr(ord("A") + i)
    ordered = sorted(mapping.items(), key=lambda kv: len(kv[0]), reverse=True)

    def scrub(v):
        if isinstance(v, str):
            for old, new in ordered:
                v = v.replace(old, new)
            return v
        if isinstance(v, list):
            return [scrub(x) for x in v]
        if isinstance(v, dict):
            return {scrub(k): scrub(x) for k, x in v.items()}
        return v

    with gzip.GzipFile(dst, "wb", mtime=0) as out:
        for ln in lines:
            out.write((json.dumps(scrub(json.loads(ln)), ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
