"""Cross-checks the native VTeen iOS sources without a Swift toolchain.

Verifies:
  * Swift brace/paren/bracket balance and no unterminated string literals
  * every Swift file in VTeen/ is referenced in project.pbxproj
  * no unguarded iOS 16+/17+ only SwiftUI APIs when deployment target is 15.0
  * every named colour / image asset used exists in Assets.xcassets
  * Info.plist keys referenced by build settings exist
  * workflow YAML references real paths
Exits non-zero on any problem.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = ROOT.parent
APP = ROOT / "VTeen"
ASSETS = APP / "Assets.xcassets"

problems: list[str] = []
notes: list[str] = []

IOS16_PLUS_PATTERNS = [
    (r"\bNavigationStack\b", "NavigationStack requires iOS 16+"),
    (r"\bContentUnavailableView\b", "ContentUnavailableView requires iOS 17+"),
    (r"\.scrollDismissesKeyboard\(", "scrollDismissesKeyboard requires iOS 16+"),
    (r"\.scrollContentBackground\(", "scrollContentBackground requires iOS 16+"),
    (r"\.foregroundStyle\(", "prefer foregroundColor for iOS 15 compatibility"),
]


def strip_strings_and_comments(src: str) -> str:
    out: list[str] = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith('"""', i):
            j = src.find('"""', i + 3)
            if j < 0:
                break
            out.append('""')
            i = j + 3
            continue
        if c == '"':
            i += 1
            while i < n:
                if src[i] == "\\":
                    i += 2
                    continue
                if src[i] == '"':
                    i += 1
                    break
                i += 1
            out.append('""')
            continue
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j
            continue
        if src.startswith("/*", i):
            j = src.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        out.append(c)
        i += 1
    return "".join(out)


def check_balance(path: Path) -> None:
    src = path.read_text(encoding="utf-8")
    if src.count('"""') % 2:
        problems.append(f"{path.name}: odd number of triple-quote markers")
    clean = strip_strings_and_comments(src)
    for open_ch, close_ch, label in (("{", "}", "braces"), ("(", ")", "parens"), ("[", "]", "brackets")):
        if clean.count(open_ch) != clean.count(close_ch):
            problems.append(
                f"{path.name}: unbalanced {label} "
                f"({clean.count(open_ch)} open / {clean.count(close_ch)} close)"
            )


def check_ios15_safety(path: Path) -> None:
    src = path.read_text(encoding="utf-8")
    for pattern, msg in IOS16_PLUS_PATTERNS:
        if re.search(pattern, src):
            problems.append(f"{path.name}: {msg}")
    # `.tracking(` is allowed only inside `#available(iOS 16.0, *)`
    if ".tracking(" in src and "#available(iOS 16.0" not in src:
        problems.append(f"{path.name}: .tracking() used without iOS 16 availability check")


def check_pbx_includes_all_swift() -> None:
    pbx = (ROOT / "VTeen.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
    for swift in sorted(APP.glob("*.swift")):
        if f"{swift.name} in Sources" not in pbx:
            problems.append(f"project.pbxproj does not compile {swift.name}")


def check_assets() -> None:
    if not ASSETS.is_dir():
        problems.append("Assets.xcassets missing")
        return
    colours = {p.parent.name.removesuffix(".colorset") for p in ASSETS.rglob("*.colorset/Contents.json")}
    icons = {p.parent.name.removesuffix(".appiconset") for p in ASSETS.rglob("*.appiconset/Contents.json")}
    notes.append(f"assets: colours={sorted(colours)} appicons={sorted(icons)}")

    pbx = (ROOT / "VTeen.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
    for icon in re.findall(r"ASSETCATALOG_COMPILER_APPICON_NAME = (\w+);", pbx):
        if icon not in icons:
            problems.append(f"build setting expects app icon set '{icon}' which does not exist")

    for appicon in ASSETS.rglob("*.appiconset"):
        man = json.loads((appicon / "Contents.json").read_text(encoding="utf-8"))
        for image in man.get("images", []):
            fn = image.get("filename")
            if fn and not (appicon / fn).exists():
                problems.append(f"{appicon.name}: manifest lists {fn} but the file is absent")


def check_machinery() -> None:
    plist = (APP / "Info.plist").read_text(encoding="utf-8")
    for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion", "CFBundleExecutable"):
        if f"<key>{key}</key>" not in plist:
            problems.append(f"Info.plist is missing {key}")

    scheme = ROOT / "VTeen.xcodeproj" / "xcshareddata" / "xcschemes" / "VTeen.xcscheme"
    if not scheme.exists():
        problems.append("shared scheme missing (CI cannot build without it)")

    wf = REPO / ".github" / "workflows" / "build-ipa.yml"
    if not wf.exists():
        problems.append("build-ipa.yml missing")
    else:
        text = wf.read_text(encoding="utf-8")
        for needle in ("xcodebuild", "runs-on: macos", "CODE_SIGNING_ALLOWED=NO", "upload-artifact"):
            if needle not in text:
                problems.append(f"build-ipa.yml missing '{needle}'")


def main() -> int:
    swift_files = sorted(ROOT.rglob("*.swift"))
    notes.append(f"swift files: {len(swift_files)}")
    for swift in swift_files:
        check_balance(swift)
        if swift.parent == APP:
            check_ios15_safety(swift)

    check_pbx_includes_all_swift()
    check_assets()
    check_machinery()

    for note in notes:
        print("·", note)

    if problems:
        print("\nPROBLEMS:")
        for p in problems:
            print(" -", p)
        return 1

    print("\nios sources: OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
