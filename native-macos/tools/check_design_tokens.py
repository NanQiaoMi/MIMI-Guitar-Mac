#!/usr/bin/env python3
"""Check that DesignSystem.swift matches design/tokens.json and that text colors are readable."""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SWIFT = ROOT / "native-macos/Sources/MIMIGuitarMac/Views/DesignSystem.swift"
TEXT_COLORS = ("ink", "muted", "woundText", "soundingText")
LINE_COLORS = ("wound", "plain", "sounding")


def luminance(color: str) -> float:
    channels = [int(color[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    linear = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]


def contrast(a: str, b: str) -> float:
    high, low = sorted((luminance(a), luminance(b)), reverse=True)
    return (high + 0.05) / (low + 0.05)


def main() -> int:
    tokens = json.loads((ROOT / "design/tokens.json").read_text())
    swift = SWIFT.read_text()
    problems = []

    found = {name: [f"#{light}", f"#{dark}"] for name, light, dark in re.findall(
        r"static let (\w+) = Color\.dynamic\(lightHex: 0x([0-9A-F]{6}), darkHex: 0x([0-9A-F]{6})\)",
        swift.split("enum MIMIPalette {")[1].split("\n}")[0])}
    if found != tokens["color"]:
        problems += [f"颜色 {name}：Swift {found.get(name)}，tokens.json {tokens['color'].get(name)}"
                     for name in sorted(found.keys() | tokens["color"].keys()) if found.get(name) != tokens["color"].get(name)]
    for enum, key in (("MIMITypeSize", "fontSize"), ("MIMIRadius", "radius")):
        values = {name: int(value) for name, value in re.findall(
            r"static let (\w+): CGFloat = (\d+)", swift.split(f"enum {enum} {{")[1].split("\n}")[0])}
        if values != tokens[key]:
            problems.append(f"{key}：Swift {values}，tokens.json {tokens[key]}")

    for index, mode in enumerate(("浅色", "深色")):
        for names, minimum in ((TEXT_COLORS, 4.5), (LINE_COLORS, 3.0)):
            for name in names:
                ratio = contrast(tokens["color"][name][index], tokens["color"]["ground"][index])
                if ratio < minimum:
                    problems.append(f"{mode} {name} 与底色对比度 {ratio:.2f}，低于 {minimum}")

    for problem in problems:
        print(problem, file=sys.stderr)
    if not problems:
        print("Design tokens match and meet the contrast limits.")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
