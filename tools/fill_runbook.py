#!/usr/bin/env python3
"""Fill RUNBOOK.md with the output that capture.sh saved under capture/.

Each task block in RUNBOOK.md is delimited by two marker lines:

    <!-- BEGIN:01 -->
    ...anything here is replaced...
    <!-- END:01 -->

This script replaces everything between the markers with a fenced block
holding capture/01-*.txt. Re-running it is safe.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RUNBOOK = ROOT / "RUNBOOK.md"
CAPTURE = ROOT / "capture"


def main() -> int:
    if not RUNBOOK.exists():
        print("RUNBOOK.md not found", file=sys.stderr)
        return 1

    captures = sorted(CAPTURE.glob("*.txt"))
    if not captures:
        print("no capture/*.txt yet - run: bash capture.sh", file=sys.stderr)
        return 1

    text = RUNBOOK.read_text(encoding="utf-8")
    filled = 0
    for path in captures:
        number = path.name.split("-", 1)[0]
        body = path.read_text(encoding="utf-8", errors="replace").strip()
        if not body:
            body = "(the command produced no output on this host)"
        block = "```text\n" + body + "\n```"
        pattern = re.compile(
            r"(<!-- BEGIN:%s -->\n).*?(<!-- END:%s -->)" % (number, number),
            re.DOTALL,
        )
        text, count = pattern.subn(
            lambda m: m.group(1) + block + "\n" + m.group(2), text
        )
        if count:
            filled += 1
        else:
            print("warning: no BEGIN/END:%s block in RUNBOOK.md" % number)

    RUNBOOK.write_text(text, encoding="utf-8")
    print("filled %d of %d capture files into RUNBOOK.md" % (filled, len(captures)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
