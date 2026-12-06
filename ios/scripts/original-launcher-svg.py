#!/usr/bin/env python3
"""Convert the seven fixed original adaptive-icon vectors to unmasked SVG.
Only the known upstream vector subset is supported. Fail closed on changes.
GPL-3.0-only; source artwork remains in app/src/main/res.
"""
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

ANDROID = "{http://schemas.android.com/apk/res/android}"
AAPT = "{http://schemas.android.com/aapt}"
ROOT = Path(__file__).resolve().parents[2] / "app/src/main/res"
OUT = Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)

def get(node, key):
    return node.attrib[ANDROID + key]

def color(value):
    if not re.fullmatch(r"#[0-9a-fA-F]{3}|#[0-9a-fA-F]{6}|#[0-9a-fA-F]{8}", value):
        raise ValueError("Unsupported color: " + value)
    if len(value) == 9:
        return "#" + value[3:], str(int(value[1:3], 16) / 255)
    return value, "1"

def vector(name, svg, defs, prefix):
    root = ET.parse(ROOT / "drawable" / (name + ".xml")).getroot()
    assert root.tag == "vector"
    assert float(get(root, "viewportWidth")) == float(get(root, "viewportHeight")) == 108
    for index, node in enumerate(root):
        assert node.tag == "path", node.tag
        data = {"d": get(node, "pathData")}
        if len(node):
            assert len(node) == 1 and node[0].tag == AAPT + "attr"
            assert node[0].get("name") == "android:fillColor"
            gradient = node[0][0]
            assert gradient.tag == "gradient" and get(gradient, "type") == "linear"
            gid = prefix + str(index)
            g = ET.SubElement(defs, "linearGradient", {
                "id": gid, "gradientUnits": "userSpaceOnUse",
                "x1": get(gradient, "startX"), "y1": get(gradient, "startY"),
                "x2": get(gradient, "endX"), "y2": get(gradient, "endY")})
            for item in gradient:
                assert item.tag == "item"
                value, alpha = color(get(item, "color"))
                ET.SubElement(g, "stop", {"offset": get(item, "offset"),
                    "stop-color": value, "stop-opacity": alpha})
            data["fill"] = "url(#" + gid + ")"
        else:
            data["fill"], data["fill-opacity"] = color(get(node, "fillColor"))
        if ANDROID + "strokeColor" in node.attrib:
            data["stroke"], data["stroke-opacity"] = color(get(node, "strokeColor"))
            data["stroke-width"] = get(node, "strokeWidth")
        ET.SubElement(svg, "path", data)

colors = {node.get("name"):node.text for node in ET.parse(ROOT / "values/colors_material_design.xml").getroot() if node.tag == "color"}
for number in range(1, 8):
    adaptive = ET.parse(ROOT / "mipmap-anydpi-v26" / ("launcher%d.xml" % number)).getroot()
    assert adaptive.tag == "adaptive-icon"
    svg = ET.Element("svg", {"xmlns":"http://www.w3.org/2000/svg","width":"1024","height":"1024","viewBox":"18 18 72 72"})
    defs = ET.SubElement(svg, "defs")
    bg = get(adaptive.find("background"), "drawable")
    fg = get(adaptive.find("foreground"), "drawable")
    if bg.startswith("@color/"):
        value, alpha = color(colors[bg.split("/", 1)[1]])
        ET.SubElement(svg, "rect", {"x":"0","y":"0","width":"108","height":"108","fill":value,"fill-opacity":alpha})
    else:
        assert bg.startswith("@drawable/")
        vector(bg.split("/", 1)[1], svg, defs, "b")
    assert fg.startswith("@drawable/")
    vector(fg.split("/", 1)[1], svg, defs, "f")
    ET.ElementTree(svg).write(OUT / ("Launcher%d.svg" % number), encoding="utf-8", xml_declaration=True)
print("Converted seven original adaptive launcher icons")
