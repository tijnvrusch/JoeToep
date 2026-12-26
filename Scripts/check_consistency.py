#!/usr/bin/env python3
"""V34.4: bewaakt dat Mac, iPhone en iPad dezelfde namen, symbolen en spelling gebruiken.

1. Namen: een knop of menuregel voor een functie uit `BrowserAction` haalt zijn naam uit die lijst, niet uit een eigen tekst.
2. Symbolen: elk SF Symbol in de app bestaat op iOS 17 en macOS 14 (anders blijft het pictogram leeg op Tijns iPad).
   Op een Mac tegen de lijst van het systeem; overal tegen `Scripts/sf_symbols_ios17.txt` (bijwerken met --update op een Mac).
3. Spelling: Brits Engels, en percentages zonder spatie, in alles wat op het scherm komt.
"""
from __future__ import annotations
import plistlib, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SYSTEM = Path("/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist")
KNOWN = ROOT / "Scripts/sf_symbols_ios17.txt"
CATALOGUE = "Models/BrowserAction.swift"
# Namen die een functie vroeger had, of die iets anders suggereren dan de lijst.
OLD_NAMES = ["Reader Mode", "Close Reader", "Export as PDF…", "Pause all", "All Tabs", "Close This Tab", "Copy as Markdown", "Request Desktop Website", "Request Mobile Website", "Desktop Site", "Mobile Site",
             "Show Later", "Show Downloads", "Show Bookmarks & History", "Library", "Unpin", "Pin", "Duplicate", "Force Refresh (restart player)", "Open Location…", "Summarise Page", "Save Frame", "Reload page",
             "Zap Elements…", "Find", "Find on Page", "Site", "Note", "Later", "New tab", "Close Others", "Toggle Picture in Picture", "PiP"]
OTHERS = ["JoeToepWatch", "JoeToepWatchWidgets", "JoeToepWidgets"]
AMERICAN = {r"customiz": "customis", r"\bcolor": "colour", r"favorite": "favourite", r"\bgray": "grey", r"\bcenter": "centre", r"organiz": "organis", r"optimiz": "optimis", r"summariz": "summaris", r"canceled": "cancelled", r"minimiz": "minimis", r"synchroniz": "synchronis", r"recogniz": "recognis"}
# Bewust anders, met reden.
ALLOWED: set[tuple[str, str]] = set()


def sources() -> list[tuple[str, str]]:
    app = [(p.relative_to(ROOT / "JoeToep").as_posix(), p.read_text()) for p in sorted((ROOT / "JoeToep").rglob("*.swift"))]
    # Ook de Watch en de widgets: daar kan de lijst zelf niet bij, maar de namen, symbolen en spelling horen gelijk te zijn.
    return app + [(p.relative_to(ROOT).as_posix(), p.read_text()) for d in OTHERS for p in sorted((ROOT / d).rglob("*.swift"))]


def strip_comments(line: str) -> str:
    out, quoted, i = "", False, 0
    while i < len(line):
        c = line[i]
        if c == "\\" and quoted:
            out += line[i:i + 2]; i += 2; continue
        if c == '"':
            quoted = not quoted
        if not quoted and line.startswith("//", i):
            break
        out += c; i += 1
    return out


def catalogue_names() -> set[str]:
    text = (ROOT / "JoeToep" / CATALOGUE).read_text()
    names: set[str] = set()
    for line in text.splitlines():
        if "Info(\"" in line:
            line = re.sub(r"words: \[.*?\]", "", line)
            names.update(re.findall(r'(?:Info\(|on: |both: )"([^"]+)"', line))
    return names


def name_problems() -> list[str]:
    names, problems = catalogue_names() | set(OLD_NAMES), []
    # Alleen waar een knop of menuregel zijn naam krijgt.
    button = re.compile(r'(?:\bLabel\(|\bButton\(|\bMenu\(|MoreAction\(|PaletteCommand\(title: |title: |\brow\(|\bquick\()"([^"\\]+)"')
    for path, text in sources():
        if path == CATALOGUE:
            continue
        for number, line in enumerate(text.splitlines(), 1):
            for found in button.findall(strip_comments(line)):
                if found in (OLD_NAMES if path.split("/")[0] in OTHERS else names) and (path, found) not in ALLOWED:
                    problems.append(f"{path}:{number}: “{found}” hoort uit BrowserAction te komen")
    return problems


SYMBOL = re.compile(r'"([a-z0-9]+(?:\.[a-z0-9]+)*)"')


def symbols() -> dict[str, str]:
    """Alles wat als symbool gebruikt wordt: direct, en via tabellen (`symbol: "…"`, Info, MoreAction)."""
    direct = re.compile(r'(?:systemImage:|systemName:|systemSymbolName:|symbol:|[sS]ymbol:?|icon:|image:)\s*(?:[^",()]*\?\s*)?"([a-z0-9][a-z0-9.]*)"(?:\s*:\s*"([a-z0-9][a-z0-9.]*)")?')
    found: dict[str, str] = {}
    for path, text in sources():
        for number, line in enumerate(text.splitlines(), 1):
            line = strip_comments(line)
            hits = [x for pair in direct.findall(line) for x in pair if x]
            if path == CATALOGUE:
                hits += re.findall(r'Info\("[^"]+", "([a-z0-9.]+)"', line) + re.findall(r'on: "[^"]+", "([a-z0-9.]+)"', line)
            # Overal elders: alles met een punt dat eruitziet als een symboolnaam dat het systeem kent maar te nieuw is.
            for name in hits:
                found.setdefault(name, f"{path}:{number}")
    return found


def availability() -> dict[str, tuple[float, float]]:
    data = plistlib.loads(SYSTEM.read_bytes())
    years = {y: (float(v["iOS"].split(".")[0]) if "iOS" in v else 99, float(v["macOS"].split(".")[0]) if "macOS" in v else 99) for y, v in data["year_to_release"].items()}
    return {name: years[str(year)] for name, year in data["symbols"].items() if str(year) in years}


def symbol_problems() -> list[str]:
    used, problems = symbols(), []
    if SYSTEM.exists():
        known = availability()
        for name, place in used.items():
            if name not in known:
                problems.append(f"{place}: symbool “{name}” bestaat niet")
            elif known[name][0] > 17 or known[name][1] > 14:
                problems.append(f"{place}: symbool “{name}” bestaat pas vanaf iOS {known[name][0]:g} / macOS {known[name][1]:g}")
        # Ook namen in tabellen die geen `systemImage:` ervoor hebben.
        for path, text in sources():
            for number, line in enumerate(text.splitlines(), 1):
                for name in SYMBOL.findall(strip_comments(line)):
                    if "." in name and name not in used and name in known and (known[name][0] > 17 or known[name][1] > 14):
                        problems.append(f"{path}:{number}: symbool “{name}” is te nieuw")
    allowed = set(KNOWN.read_text().split()) if KNOWN.exists() else set()
    problems += [f"{place}: symbool “{name}” staat niet in {KNOWN.name} (python3 Scripts/check_consistency.py --update op een Mac)" for name, place in used.items() if name not in allowed]
    return problems


def spelling_problems() -> list[str]:
    problems = []
    for path, text in sources():
        for number, line in enumerate(text.splitlines(), 1):
            code = strip_comments(line)
            if "words:" in code or "keywords" in code:
                continue   # zoekwoorden kennen beide spellingen
            for literal in re.findall(r'"((?:[^"\\]|\\.)*)"', code):
                shown = re.sub(r"\\\(.*?\)", "", literal)
                if " " not in shown and not shown[:1].isupper():
                    continue   # sleutel, css of code
                if re.search(r"[{};=<>]|var\(|--|document\.", shown):
                    continue
                shown = shown.replace("Control Center", "").replace("Minimize", "")   # zo heten ze bij Apple; "Minimize" is een waarde van macOS
                for wrong, right in AMERICAN.items():
                    if re.search(wrong, shown, re.I):
                        problems.append(f"{path}:{number}: “{literal[:60]}” — Brits: {right}…")
                if re.search(r"(\d|\)) %(\W|$)", literal):
                    problems.append(f"{path}:{number}: “{literal[:60]}” — percentage zonder spatie")
    return problems


def main() -> int:
    if "--update" in sys.argv:
        known = availability()
        good = sorted(n for n in symbols() if n in known and known[n][0] <= 17 and known[n][1] <= 14)
        KNOWN.write_text("\n".join(good) + "\n"); print(f"{len(good)} symbolen vastgelegd"); return 0
    problems = name_problems() + symbol_problems() + spelling_problems()
    for p in problems:
        print("FAIL " + p, file=sys.stderr)
    print(f"namen, {len(symbols())} symbolen en spelling: " + ("in orde" if not problems else f"{len(problems)} problemen"))
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main())
