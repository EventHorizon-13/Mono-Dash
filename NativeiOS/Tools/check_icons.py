# SPDX-License-Identifier: GPL-3.0-only
"""Check that every native glyph is a template with a 24-unit drawing area."""
from pathlib import Path
import json
import re
from xml.etree import ElementTree as ET

app = Path(__file__).resolve().parents[1] / "App"
catalog = app / "LineIcons.xcassets"
source = (app / "MonoIcon.swift").read_text()
names = {word.strip() for row in re.findall(r"^    case (.+)$", source, re.M)
         for word in row.split(",")}
assets = {"mono-" + name for name in names}
assert assets == {p.stem for p in catalog.glob("*.imageset")}, "Icon catalog and Swift cases disagree"
tabs = ["wave", "globe", "folder", "box", "more"]
workspace = (app / "PanelWorkspace.swift").read_text()
assert re.findall(r'Tab\([^,]+,\s*image:\s*MonoIcon\.(\w+)\.asset', workspace) == tabs
for name in sorted(names):
    directory = catalog / f"mono-{name}.imageset"
    metadata = json.loads((directory / "Contents.json").read_text())
    assert metadata["properties"]["template-rendering-intent"] == "template", name
    assert metadata["properties"]["preserves-vector-representation"], name
    assert len(metadata["images"]) == 1, name
    root = ET.parse(directory / metadata["images"][0]["filename"]).getroot()
    assert root.get("viewBox") == "0 0 24 24" and len(root) > 0, name
    assert root.get("stroke-linecap") == root.get("stroke-linejoin") == "round", name
    if name in tabs:
        assert root.get("width") == root.get("height") == "24", name
        assert root.get("stroke-width") == "1.7", name
        if name != "more":
            assert all(el.get("fill", "none") == "none" for el in root.iter()), name
print(f"PASS: {len(names)} vector templates and five tab bindings")
