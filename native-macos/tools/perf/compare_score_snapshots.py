#!/usr/bin/env python3
"""Check that two score-snapshot runs drew exactly the same pixels and cursor.

Usage: compare_score_snapshots.py <before output folder> <after output folder>

Run both on the same Mac: another macOS version or display scale draws text differently.
"""
import json
import sys
from pathlib import Path


def load(folder: str) -> tuple[dict, dict]:
    path = Path(folder) / "runs" / "score-snapshot-1.json"
    if not path.is_file():
        sys.exit(f"找不到 {path}")
    run = json.loads(path.read_text())
    if not run.get("ok"):
        sys.exit(f"{path} 无效：{run.get('error', '')}")
    return {entry["name"]: entry for entry in run["scores"]}, run.get("environment", {})


def main() -> int:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    before, before_env = load(sys.argv[1])
    after, after_env = load(sys.argv[2])
    if before_env.get("macOS") != after_env.get("macOS"):
        print(f"警告：系统版本不同（{before_env.get('macOS')} 与 {after_env.get('macOS')}），像素不可比")
    failed = before.keys() != after.keys()
    for name in sorted(before.keys() | after.keys()):
        a, b = before.get(name), after.get(name)
        if a is None or b is None:
            print(f"缺失  {name}")
        elif a.get("cursor") != b.get("cursor"):
            failed = True
            print(f"不同  {name}：光标样式由「{a.get('cursor')}」变为「{b.get('cursor')}」")
        elif a["sha256"] == b["sha256"]:
            print(f"一致  {name}（{a['width']}×{a['height']}）")
        else:
            failed = True
            print(f"不同  {name}：对比两边 runs/score-snapshot-1.scores/{name}.png")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
