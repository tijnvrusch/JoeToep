#!/usr/bin/env python3
"""V28: elk zoekresultaat in de instellingen moet naar de pagina wijzen waar de instelling echt staat, en daar een anker hebben."""
import re, sys
from pathlib import Path
V = Path(__file__).resolve().parents[1] / "JoeToep/Views"
help_src = (V / "SettingHelp.swift").read_text()
settings = (V / "SettingsView.swift").read_text()
def dictionary(name):
    m = re.search(r"static let %s: (?:\[String: String\]|Set<String>) = \[(.*?)\n    \]" % name, help_src, re.S)
    return m.group(1) if m else ""
PAIR = re.compile(r'(?<![\w:] )"((?:[^"\\]|\\.)*)":\s*"((?:[^"\\]|\\.)*)"')
const = dict(re.findall(r'static let (v\d+Page) = "([^"]+)"', help_src))
pages = dict(PAIR.findall(dictionary("v20Pages"))); pages.update(dict(PAIR.findall(dictionary("pages"))))
titles = {}
for d in ("texts", "v20Texts", "v26Texts", "v27Texts", "v28Texts", "v29Texts"):
    for t, _ in PAIR.findall(dictionary(d)):
        fallback = const.get(d.replace("Texts", "Page"), "Playback & Picture in Picture")
        titles[t] = pages.get(t, fallback)
# struct → pagina (uit page(_:)), inclusief geneste pagina-structs.
block = settings[settings.index("func page(_ name: String)"):]; block = block[:block.index("\n    }\n")]
struct_page = {}
for name, struct in re.findall(r'case ([^:]+): (\w+)\(', block):
    name = name.strip(); struct_page.setdefault(struct, const.get(name.split(".")[-1], name.strip('"')))
struct_page["PlaybackSettings"] = "Playback & Picture in Picture"
where, used = {}, {}
for f in V.glob("*.swift"):
    s = f.read_text()
    marks = [(m.start(), m.group(1)) for m in re.finditer(r"^(?:private |fileprivate )?struct (\w+)\b", s, re.M)] + [(len(s), None)]
    for (a, name), (b, _) in zip(marks, marks[1:]):
        body = s[a:b]; used[name] = body
        for t in re.findall(r'(?:SettingToggle|SettingPicker|settingAnchor)\(\s*"((?:[^"\\]|\\.)*)"', body): where.setdefault(t, set()).add(name)
def page_of(struct, depth=0):
    if struct in struct_page: return {struct_page[struct]}
    if depth > 3: return set()
    return set().union(*[page_of(o, depth + 1) for o, b in used.items() if o != struct and re.search(r"\b%s\(" % struct, b)] or [set()])
bad = 0
for t, page in sorted(titles.items()):
    if t == page: continue   # zoekresultaat voor de pagina als geheel
    if t not in where: print(f"GEEN ANKER  {t!r} → {page}"); bad += 1; continue
    real = set().union(*[page_of(s) for s in where[t]])
    if real and page not in real: print(f"VERKEERD    {t!r}: zoekt op {page!r}, staat op {sorted(real)}"); bad += 1
# V34.4: `SettingDevices` moet kloppen met de #if-blokken in de schermen, anders vindt de zoekfunctie iets dat er niet staat.
devices = (V.parent / "Models/SettingDevices.swift").read_text()
def listed(name): return set(re.findall(r'"((?:[^"\\]|\\.)*)"', re.search(r"static let %s: Set<String> = \[(.*?)\]\n" % name, devices, re.S).group(1)))
both, seen = {"mac", "touch"}, {}
for f in V.glob("*.swift"):
    if f.name == "SettingHelp.swift": continue
    stack = []
    for line in f.read_text().split("\n"):
        t = line.strip()
        if t.startswith("#if"): stack.append({"mac"} if t == "#if os(macOS)" else {"touch"} if t == "#if os(iOS)" else both)
        elif t.startswith("#else"): stack[-1] = both - stack[-1] or both
        elif t.startswith("#endif"): stack.pop()
        else:
            here = both.intersection(*stack) if stack else both
            for x in re.findall(r'"((?:[^"\\]|\\.)*)"', line):
                if x in titles: seen[x] = seen.get(x, set()) | here
expected = {"mac": listed("onlyMac"), "touch": listed("onlyTouch") | listed("onlyPhone")}
for side, names in expected.items():
    found = {t for t, w in seen.items() if w == {side}}
    for t in sorted(found ^ names): print(f"APPARAAT    {t!r}: " + ("staat alleen op " + side + ", maar niet in SettingDevices" if t in found else "hoort volgens SettingDevices alleen bij " + side)); bad += 1
for name in ("onlyMac", "onlyTouch", "onlyPhone", "notPhone"):
    for t in sorted(listed(name) - set(titles)): print(f"ONBEKEND    {t!r} in SettingDevices.{name}"); bad += 1
print(f"{len(titles)} instellingen, {bad} problemen")
sys.exit(1 if bad else 0)
