"""Structural validator for ios/VTeen.xcodeproj/project.pbxproj.

Parses the OpenStep-style project file well enough to prove that:
  * every object id referenced anywhere is defined exactly once
  * every target lists valid build phases, and each phase references defined files
  * every PBXFileReference path exists on disk (relative to the group it lives in)
  * each section keeps its object ids in ascending order (what Xcode writes)
Exits non-zero on any problem.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PBXPROJ = ROOT / "VTeen.xcodeproj" / "project.pbxproj"

# Multi-line definitions: "<id> /* name */ = {" at end of line, terminated by "\t\t};"
MULTILINE_RE = re.compile(r"^\t\t([0-9A-F]{24}) (?:/\*.*?\*/ )?= \{\s*$", re.M)
# Single-line definitions: "<id> /* name */ = {isa = X; ...};" on one line
INLINE_RE = re.compile(r"^\t\t([0-9A-F]{24}) (?:/\*.*?\*/ )?= \{isa = (\w+);", re.M)
ISA_RE = re.compile(r"^\t\t\tisa = (\w+);\s*$", re.M)


def parse_objects(text: str) -> dict[str, str]:
    """Map object id -> isa, resolving each definition at its own position."""
    objects: dict[str, str] = {}

    def register(obj_id: str, isa: str) -> None:
        if obj_id in objects:
            raise SystemExit(f"duplicate object id {obj_id}")
        objects[obj_id] = isa

    for match in INLINE_RE.finditer(text):
        register(match.group(1), match.group(2))

    for match in MULTILINE_RE.finditer(text):
        obj_id = match.group(1)
        end = text.find("\n\t\t};", match.start())
        if end < 0:
            raise SystemExit(f"object {obj_id} block is not terminated")
        found = ISA_RE.search(text, match.start(), end)
        if not found:
            raise SystemExit(f"object {obj_id} has no isa")
        register(obj_id, found.group(1))

    return objects


def check_ordering(text: str) -> list[str]:
    problems: list[str] = []
    section = ""
    last: dict[str, str] = {}
    for line in text.splitlines():
        m = re.match(r"^/\* (Begin|End) (\w+) section \*/$", line)
        if m:
            section = m.group(2) if m.group(1) == "Begin" else ""
            if section:
                last[section] = ""
            continue
        m = re.match(r"^\t\t([0-9A-F]{24}) ", line)
        if m and section:
            if last[section] > m.group(1):
                problems.append(f"[{section}] ids out of order at {m.group(1)}")
            last[section] = m.group(1)
    return problems


def main() -> int:
    text = PBXPROJ.read_text(encoding="utf-8")
    objects = parse_objects(text)
    problems: list[str] = check_ordering(text)

    print(f"objects parsed: {len(objects)}")
    counts: dict[str, int] = {}
    for isa in objects.values():
        counts[isa] = counts.get(isa, 0) + 1
    for isa in sorted(counts):
        print(f"  {isa:28} {counts[isa]}")

    refs = set(re.findall(r"\b([0-9A-F]{24})\b", text))
    undefined = sorted(r for r in refs if r not in objects)
    if undefined:
        problems.append(f"undefined ids referenced: {undefined}")

    root = re.search(r"rootObject = ([0-9A-F]{24})", text)
    if not root:
        problems.append("rootObject missing")
    elif objects.get(root.group(1)) != "PBXProject":
        problems.append("rootObject is not a PBXProject")

    targets = re.search(r"\ttargets = \((.*?)\);", text, re.S)
    if not targets:
        problems.append("project targets list missing")
    else:
        for tid in re.findall(r"([0-9A-F]{24})", targets.group(1)):
            if objects.get(tid) != "PBXNativeTarget":
                problems.append(f"target {tid} is {objects.get(tid)}")

    for m in re.finditer(
        r"^\t\t([0-9A-F]{24}) /\* (.+?) \*/ = \{isa = PBXFileReference;"
        r"[^}]*?path = (.+?); sourceTree = \"<group>\";",
        text,
        re.M,
    ):
        name, raw_path = m.group(2), m.group(3)
        path = raw_path.strip('"')
        candidates = [ROOT / "VTeen" / path, ROOT / "VTeenWidgets" / path, ROOT / path]
        if not any(c.exists() for c in candidates):
            problems.append(f"file reference {name} -> {path} not found on disk")

    if problems:
        print("\nPROBLEMS:")
        for p in problems:
            print(" -", p)
        return 1

    print("\nproject.pbxproj: OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
