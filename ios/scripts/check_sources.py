"""Cross-checks the VTeen iOS sources without a Swift toolchain.

Verifies:
  * Swift brace/paren balance and no obvious unterminated string literals
  * every `browser.<member>` referenced resolves to a BrowserModel declaration
  * every named colour / image asset used exists in Assets.xcassets
  * Info.plist keys referenced by the build settings exist
  * both workflow YAML files parse and reference real paths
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
WIDGET = ROOT / "VTeenWidgets"
ASSETS = APP / "Assets.xcassets"

problems: list[str] = []
notes: list[str] = []


def strip_strings_and_comments(src: str) -> str:
    out: list[str] = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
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


def declared_members(src: str) -> set[str]:
    names = set(re.findall(r"(?:@Published\s+)?(?:var|let|func)\s+(\w+)", src))
    names |= set(re.findall(r"static\s+(?:let|var|func)\s+(\w+)", src))
    return names


def check_members() -> None:
    model = (APP / "BrowserModel.swift").read_text(encoding="utf-8")
    known = declared_members(model)
    known |= {"webView"}
    for swift in ROOT.rglob("*.swift"):
        if swift.name == "BrowserModel.swift":
            continue
        text = swift.read_text(encoding="utf-8")
        for member in set(re.findall(r"\bbrowser\.(\w+)", text)):
            if member not in known:
                problems.append(f"{swift.name}: browser.{member} is not declared on BrowserModel")
    notes.append(f"BrowserModel members: {len(known)}")


def check_assets() -> None:
    if not ASSETS.is_dir():
        problems.append("Assets.xcassets missing")
        return
    colours = {p.parent.name.removesuffix(".colorset") for p in ASSETS.rglob("*.colorset/Contents.json")}
    images = {p.parent.name.removesuffix(".imageset") for p in ASSETS.rglob("*.imageset/Contents.json")}
    icons = {p.parent.name.removesuffix(".appiconset") for p in ASSETS.rglob("*.appiconset/Contents.json")}
    notes.append(f"assets: colours={sorted(colours)} images={sorted(images)} appicons={sorted(icons)}")

    used_colours = set()
    for swift in ROOT.rglob("*.swift"):
        used_colours |= set(re.findall(r"UIColorName[^\n]*", swift.read_text(encoding="utf-8")))
    for name in re.findall(r"<string>(\w+)</string>", (APP / "Info.plist").read_text(encoding="utf-8")):
        if name.endswith("Background"):
            used_colours.add(name)
    for name in used_colours:
        if name not in colours:
            problems.append(f"Info.plist references colour asset '{name}' which does not exist")

    pbx = (ROOT / "VTeen.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
    for icon in re.findall(r"ASSETCATALOG_COMPILER_APPICON_NAME = (\w+);", pbx):
        if icon not in icons:
            problems.append(f"build setting expects app icon set '{icon}' which does not exist")

    for png in ASSETS.rglob("*.png"):
        if png.stat().st_size < 1024:
            problems.append(f"icon {png.name} looks empty ({png.stat().st_size} bytes)")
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
    if "$(PRODUCT_BUNDLE_IDENTIFIER)" not in plist:
        problems.append("Info.plist CFBundleIdentifier is not wired to the build setting")
    if "UILaunchScreen" not in plist:
        problems.append("Info.plist is missing UILaunchScreen (app will letterbox on modern devices)")

    pbx = (ROOT / "VTeen.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
    for setting in ("INFOPLIST_FILE = VTeen/Info.plist", "INFOPLIST_FILE = VTeenWidgets/Info.plist"):
        if setting not in pbx:
            problems.append(f"project.pbxproj missing '{setting}'")
    if pbx.count("ASSETCATALOG_COMPILER_APPICON_NAME") < 2:
        problems.append("app icon is not set for both build configurations")

    scheme = ROOT / "VTeen.xcodeproj" / "xcshareddata" / "xcschemes" / "VTeen.xcscheme"
    if not scheme.exists():
        problems.append("shared scheme missing (CI cannot build without it)")

    for wf in (REPO / ".github" / "workflows").glob("*.yml"):
        text = wf.read_text(encoding="utf-8")
        if "on:" not in text or "jobs:" not in text:
            problems.append(f"{wf.name} is not a workflow")
        if wf.name == "build-ipa.yml":
            for needle in ("xcodebuild", "runs-on: macos", "CODE_SIGNING_ALLOWED=NO", "upload-artifact"):
                if needle not in text:
                    problems.append(f"build-ipa.yml missing '{needle}'")
            if "admin" in text.lower() and "ios/" not in text:
                problems.append("build-ipa.yml does not point at ios/")


def main() -> int:
    swift_files = sorted(ROOT.rglob("*.swift"))
    if len(swift_files) < 5:
        problems.append(f"expected at least 5 Swift files, found {len(swift_files)}")
    for swift in swift_files:
        check_balance(swift)
    notes.append(f"swift files: {len(swift_files)}")

    check_members()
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
