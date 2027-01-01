#!/usr/bin/env python3
"""Summarize PerfProbe run files into per-scenario medians.

Usage:
  python3 -I native-macos/tools/perf/summarize_perf.py --runs <dir> [--out summary.json]
  python3 -I native-macos/tools/perf/summarize_perf.py --compare <before/summary.json> <after/summary.json>
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path

METRICS = [
    ("bootstrapMs", "启动完成 ms"),
    ("homeReadyMs", "首页数据就绪 ms"),
    ("cpuSeconds", "窗口 CPU 秒"),
    ("p50Ms", "心跳 P50 ms"),
    ("p95Ms", "心跳 P95 ms"),
    ("p99Ms", "心跳 P99 ms"),
    ("maxMs", "心跳最大 ms"),
    ("over100Ms", "超 100ms 次数"),
]


def flatten(run: dict) -> dict:
    milestones = run.get("milestonesMs", {})
    window = run.get("window", {})
    heartbeat = window.get("heartbeat", {})
    return {
        "bootstrapMs": milestones.get("bootstrapComplete"),
        "homeReadyMs": milestones.get("homeDataReady"),
        "cpuSeconds": window.get("cpuSeconds"),
        "p50Ms": heartbeat.get("p50Ms"),
        "p95Ms": heartbeat.get("p95Ms"),
        "p99Ms": heartbeat.get("p99Ms"),
        "maxMs": heartbeat.get("maxMs"),
        "over100Ms": heartbeat.get("over100Ms"),
    }


def summarize(runs_dir: Path, catalog_kind: str) -> dict:
    scenarios: dict[str, dict] = {}
    environment = None
    for path in sorted(runs_dir.glob("*.json")):
        run = json.loads(path.read_text())
        name = run.get("scenario", path.stem.rsplit("-", 1)[0])
        entry = scenarios.setdefault(name, {"valid": [], "invalid": []})
        if run.get("ok"):
            entry["valid"].append(flatten(run))
            entry.setdefault("byAction", []).append(run.get("byAction", {}))
            environment = environment or run.get("environment")
        else:
            entry["invalid"].append({"file": path.name, "error": run.get("error", "")})
    result = {"schema": "mimi-perf-summary/1", "catalog": catalog_kind, "environment": environment, "scenarios": {}}
    for name, entry in scenarios.items():
        medians = {}
        for key, _ in METRICS:
            values = [v[key] for v in entry["valid"] if v.get(key) is not None]
            medians[key] = statistics.median(values) if values else None
        by_action = {}
        for runs_actions in entry.get("byAction", []):
            for label, stats in runs_actions.items():
                bucket = by_action.setdefault(label, {"cpuSeconds": [], "gigaInstructions": [], "maxMs": [], "over100Ms": [], "modelChanges": []})
                for key in bucket:
                    bucket[key].append(stats.get(key, 0))
        action_medians = {label: {k: statistics.median(v) for k, v in b.items()} for label, b in by_action.items()}
        result["scenarios"][name] = {"validRuns": len(entry["valid"]), "invalidRuns": entry["invalid"], "median": medians, "byAction": action_medians}
    return result


def fmt(value) -> str:
    if value is None:
        return "—"
    if isinstance(value, float):
        return f"{value:.3f}" if value < 10 else f"{value:.1f}"
    return str(value)


def print_table(summary: dict) -> None:
    env = summary.get("environment") or {}
    print(f"\n曲库：{summary.get('catalog')}  架构：{env.get('arch', '?')}  macOS：{env.get('macOS', '?')}  CPU 核数：{env.get('logicalCPUs', '?')}")
    names = list(summary["scenarios"])
    if not names:
        print("没有任何结果文件：应用可能在写出结果前退出或超时，请查看 runs/ 下的 .log。")
        return
    print("| 指标 | " + " | ".join(names) + " |")
    print("|---|" + "---|" * len(names))
    for key, label in METRICS:
        print(f"| {label} | " + " | ".join(fmt(summary["scenarios"][n]["median"].get(key)) for n in names) + " |")
    print("| 有效 / 无效轮数 | " + " | ".join(f"{summary['scenarios'][n]['validRuns']} / {len(summary['scenarios'][n]['invalidRuns'])}" for n in names) + " |")
    for n in names:
        actions = summary["scenarios"][n].get("byAction") or {}
        if len(actions) > 1:
            print(f"\n{n} 按动作（每轮合计，取各轮中位数）")
            print("| 动作 | CPU 秒 | 指令数（十亿） | 最长卡顿 ms | 超 100ms | 模型变更通知 |")
            print("|---|---|---|---|---|---|")
            for label, m in actions.items():
                print(f"| {label} | {fmt(m['cpuSeconds'])} | {fmt(m.get('gigaInstructions'))} | {fmt(m['maxMs'])} | {fmt(m['over100Ms'])} | {fmt(m.get('modelChanges'))} |")
    for n in names:
        for bad in summary["scenarios"][n]["invalidRuns"]:
            print(f"  无效：{bad['file']} — {bad['error']}")


def compare(before: dict, after: dict) -> None:
    print("| 场景 | 指标 | 之前 | 之后 | 变化 |")
    print("|---|---|---|---|---|")
    for name in after["scenarios"]:
        if name not in before["scenarios"]:
            continue
        for key, label in METRICS:
            a = before["scenarios"][name]["median"].get(key)
            b = after["scenarios"][name]["median"].get(key)
            change = "—" if a in (None, 0) or b is None else f"{(b - a) / a * 100:+.1f}%"
            print(f"| {name} | {label} | {fmt(a)} | {fmt(b)} | {change} |")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--runs", type=Path)
    parser.add_argument("--catalog-kind", default="unknown")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--compare", nargs=2, type=Path, metavar=("BEFORE", "AFTER"))
    args = parser.parse_args()
    if args.compare:
        compare(json.loads(args.compare[0].read_text()), json.loads(args.compare[1].read_text()))
        return 0
    if not args.runs:
        parser.error("--runs or --compare is required")
    summary = summarize(args.runs, args.catalog_kind)
    if args.out:
        args.out.write_text(json.dumps(summary, ensure_ascii=False, indent=2))
    print_table(summary)
    return 0 if all(s["validRuns"] > 0 for s in summary["scenarios"].values()) and summary["scenarios"] else 1


if __name__ == "__main__":
    sys.exit(main())
