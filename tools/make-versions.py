#!/usr/bin/env python3
"""Builds the trainee and instructor versions of every lab from one source file.

Source files live in <folder>/src/*.md. Two kinds of blocks:

    <!-- instructor -->            shown only in the instructor version,
    ...                            rendered as an "Instructor notes" callout
    <!-- /instructor -->

    <!-- trainee -->               shown only in the trainee version
    ...
    <!-- /trainee -->

Output: <folder>/trainee/*.md and <folder>/instructor/*.md
Usage:  python3 tools/make-versions.py            (from the repo root)
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
BLOCK = re.compile(r"<!-- (instructor|trainee) -->\n(.*?)\n<!-- /\1 -->\n?", re.S)


def callout(body: str) -> str:
    lines = ["> **🎓 Instructor notes**", ">"]
    lines += [("> " + l) if l.strip() else ">" for l in body.strip("\n").split("\n")]
    return "\n".join(lines) + "\n"


def render(text: str, version: str) -> str:
    def repl(m):
        kind, body = m.group(1), m.group(2)
        if kind == "instructor":
            return callout(body) + "\n" if version == "instructor" else ""
        return body + "\n" if version == "trainee" else ""

    out = BLOCK.sub(repl, text)
    if "<!-- instructor" in out or "<!-- trainee" in out:
        raise ValueError("unbalanced block marker")
    out = re.sub(r"\n{3,}", "\n\n", out)
    if version == "instructor":
        out = re.sub(r"^# (.+)$", r"# \1 (instructor version)", out, count=1, flags=re.M)
    return out


def main() -> int:
    count = 0
    for src in sorted(ROOT.glob("**/src/*.md")):
        folder = src.parent.parent
        text = src.read_text(encoding="utf-8")
        for version in ("trainee", "instructor"):
            dest = folder / version / src.name
            dest.parent.mkdir(exist_ok=True)
            try:
                dest.write_text(render(text, version), encoding="utf-8")
            except ValueError as e:
                print(f"ERROR {src}: {e}")
                return 1
            count += 1
    print(f"{count} files written")
    return 0


if __name__ == "__main__":
    sys.exit(main())
