#!/usr/bin/env python3
"""Generate a deterministic synthetic catalog for native macOS performance baselines.

The schema and indexes mirror tools/export_catalog.py exactly, so CatalogStore runs the same
queries and query plans as against the real bundled catalog. Row count defaults to the real
catalog size (16,233 scores, 8 articles), and the nine home "masterpiece" IDs are included so
the home page renders every section.

Synthetic rows contain no real titles, artists or media. score_url values point at files that
do not exist, so thumbnails and playback are out of scope for baselines built on this catalog.

Usage:
  python3 -I native-macos/tools/perf/generate_synthetic_catalog.py --out <content-dir>
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import random
import sqlite3
import sys
from pathlib import Path

DEFAULT_SCORES = 16_233
DEFAULT_ARTICLES = 8
DEFAULT_SEED = 20261203

# Must match AppModel.masterpieceIDs so the home page masterpiece section is populated.
MASTERPIECE_IDS = [
    "1sdc49P3eKm", "1sdiivPR3YW", "1sdjKw3nhA0", "1yDFAg9Z3mU", "1sdikNKaVJg",
    "1sdixfUd4Vc", "20oEfH3di0w", "1sdcWsfNEe0", "1yDFB6u7GnQ",
]

SCHEMA = """
PRAGMA journal_mode = DELETE;
PRAGMA synchronous = OFF;
BEGIN IMMEDIATE;
CREATE TABLE catalog (
    id TEXT PRIMARY KEY NOT NULL,
    title TEXT NOT NULL,
    artist TEXT,
    category TEXT NOT NULL DEFAULT 'guitar',
    difficulty INTEGER NOT NULL DEFAULT 0,
    style INTEGER,
    key TEXT,
    tuning TEXT,
    sheet_form INTEGER NOT NULL DEFAULT 0,
    bpm INTEGER,
    time_sig TEXT,
    capo INTEGER NOT NULL DEFAULT 0,
    tuning_text TEXT,
    heat INTEGER NOT NULL DEFAULT 0,
    uploader TEXT,
    publish_date TEXT,
    format TEXT NOT NULL DEFAULT 'gp',
    score_url TEXT,
    xhe_url TEXT,
    screenshot_url TEXT,
    description TEXT,
    tags TEXT NOT NULL DEFAULT '[]',
    created_at TEXT,
    updated_at TEXT
);
CREATE INDEX catalog_heat_idx ON catalog(heat DESC, title COLLATE NOCASE);
CREATE INDEX catalog_title_idx ON catalog(title COLLATE NOCASE, id);
CREATE INDEX catalog_category_heat_idx ON catalog(category, heat DESC);
CREATE INDEX catalog_artist_idx ON catalog(artist COLLATE NOCASE);
CREATE INDEX catalog_difficulty_idx ON catalog(difficulty DESC, heat DESC);
CREATE INDEX catalog_publish_date_idx ON catalog(publish_date DESC, title COLLATE NOCASE);
CREATE INDEX catalog_style_idx ON catalog(style);
CREATE INDEX catalog_key_idx ON catalog(key);
CREATE INDEX catalog_tuning_idx ON catalog(tuning);
CREATE INDEX catalog_sheet_form_idx ON catalog(sheet_form);
CREATE TABLE articles (
    id TEXT PRIMARY KEY NOT NULL,
    title TEXT NOT NULL,
    content TEXT NOT NULL,
    category TEXT,
    views INTEGER NOT NULL DEFAULT 0,
    created_at TEXT
);
CREATE TABLE export_metadata (
    key TEXT PRIMARY KEY NOT NULL,
    value TEXT NOT NULL
);
"""

SYLLABLES = list("晴空山海风月星河光影花雨夜歌心路远方春秋夏冬梦城故乡青石桥边少年时间旅行回声微笑温柔岁月白云江湖")
KEYS = ["C", "G", "D", "A", "E", "F", "Am", "Em", "Dm", "Bm", "Bb", "Eb"]
TUNINGS = [("standard", "标准 EADGBE"), ("dropd", "Drop D"), ("halfdown", "降半音"), ("gcea", "GCEA")]
TIME_SIGS = ["4/4", "3/4", "6/8", "2/4"]
FORMATS = ["gp", "gp5", "gpx", "xhe"]
TAG_POOL = ["流行", "民谣", "指弹", "弹唱", "摇滚", "入门", "进阶", "经典", "影视", "校园"]
ID_ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"


def synthetic_id(rng: random.Random, used: set[str]) -> str:
    while True:
        value = "s" + "".join(rng.choice(ID_ALPHABET) for _ in range(10))
        if value not in used:
            used.add(value)
            return value


def phrase(rng: random.Random, low: int, high: int) -> str:
    return "".join(rng.choice(SYLLABLES) for _ in range(rng.randint(low, high)))


def build_rows(count: int, rng: random.Random, now: dt.datetime) -> list[tuple]:
    used = set(MASTERPIECE_IDS)
    artists = [phrase(rng, 2, 4) for _ in range(640)]
    ids = list(MASTERPIECE_IDS) + [synthetic_id(rng, used) for _ in range(max(0, count - len(MASTERPIECE_IDS)))]
    rows = []
    for index, score_id in enumerate(ids[:count]):
        category = rng.choices(["guitar", "ukulele", "bass"], weights=[78, 18, 4])[0]
        tuning, tuning_text = rng.choice(TUNINGS[:3] if category != "ukulele" else TUNINGS[3:])
        # Heavy-tailed heat, like real play counts; masterpieces sit near the top.
        heat = min(int(rng.paretovariate(1.3) * 120), 40_000) + (50_000 if index < len(MASTERPIECE_IDS) else 0)
        published = now - dt.timedelta(days=rng.random() ** 2 * 900, seconds=rng.randint(0, 86_399))
        stamp = published.strftime("%Y-%m-%dT%H:%M:%S.000Z")
        fmt = rng.choice(FORMATS)
        rows.append((
            score_id,
            phrase(rng, 2, 7),
            rng.choice(artists),
            category,
            rng.randint(1, 5),
            rng.randint(0, 9),
            rng.choice(KEYS),
            tuning,
            rng.randint(0, 3),
            rng.randint(60, 180),
            rng.choice(TIME_SIGS),
            rng.choice([0, 0, 0, 1, 2, 3, 5]),
            tuning_text,
            heat,
            phrase(rng, 2, 3),
            stamp,
            fmt,
            f"/storage/synthetic/{score_id}.{fmt}",
            f"/storage/synthetic/{score_id}.xhe" if rng.random() < 0.25 else None,
            f"/storage/synthetic/{score_id}.webp" if rng.random() < 0.97 else None,
            phrase(rng, 12, 40),
            json.dumps(rng.sample(TAG_POOL, rng.randint(1, 3)), ensure_ascii=False),
            stamp,
            stamp,
        ))
    return rows


def build_articles(count: int, rng: random.Random, now: dt.datetime) -> list[tuple]:
    rows = []
    for index in range(count):
        created = (now - dt.timedelta(days=index * 11 + 3)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
        body = "\n\n".join(phrase(rng, 40, 120) for _ in range(rng.randint(6, 14)))
        rows.append((f"synthetic-article-{index + 1}", phrase(rng, 4, 10), body, rng.choice(["乐理", "技巧", "器材"]), rng.randint(50, 9_000), created))
    return rows


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", required=True, type=Path, help="Content directory to create; catalog.sqlite is written inside it.")
    parser.add_argument("--scores", type=int, default=DEFAULT_SCORES)
    parser.add_argument("--articles", type=int, default=DEFAULT_ARTICLES)
    parser.add_argument("--seed", type=int, default=DEFAULT_SEED)
    parser.add_argument("--force", action="store_true", help="Replace an existing synthetic catalog.sqlite in --out.")
    args = parser.parse_args()

    if args.scores < len(MASTERPIECE_IDS):
        parser.error(f"--scores must be at least {len(MASTERPIECE_IDS)}")
    args.out.mkdir(parents=True, exist_ok=True)
    target = args.out / "catalog.sqlite"
    if target.exists():
        if not args.force:
            print(f"{target} already exists; pass --force to replace it.", file=sys.stderr)
            return 1
        # Only ever replace a catalog this script produced.
        with sqlite3.connect(f"file:{target}?mode=ro", uri=True) as probe:
            marker = probe.execute("SELECT value FROM export_metadata WHERE key = 'source'").fetchone()
        if not marker or marker[0] != "synthetic-perf-baseline":
            print(f"{target} is not a synthetic baseline catalog; refusing to replace it.", file=sys.stderr)
            return 1
        target.unlink()

    rng = random.Random(args.seed)
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    database = sqlite3.connect(target)
    try:
        database.executescript(SCHEMA)
        database.executemany("INSERT INTO catalog VALUES (" + ",".join("?" * 24) + ")", build_rows(args.scores, rng, now))
        database.executemany("INSERT INTO articles VALUES (?, ?, ?, ?, ?, ?)", build_articles(args.articles, rng, now))
        metadata = {
            "source": "synthetic-perf-baseline",
            "seed": str(args.seed),
            "scores": str(args.scores),
            "articles": str(args.articles),
            "generatedAt": now.isoformat(),
        }
        database.executemany("INSERT INTO export_metadata VALUES (?, ?)", metadata.items())
        database.execute("COMMIT")
    finally:
        database.close()
    print(json.dumps({"catalog": str(target), "scores": args.scores, "articles": args.articles, "seed": args.seed}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
