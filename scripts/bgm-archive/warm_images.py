#!/usr/bin/env python3
"""Politely warm cache.db image_cache with real lain.bgm.tv cover/avatar URLs
for ALL anime subjects (via bulk /v0/subjects paging + HEAD fallback), plus
top studios/persons and characters in archive.db.

Safe to run alongside a live doki-bgm-archive server (WAL mode + batched commits).
Skips any ID already present in image_cache so repeated runs only fill new titles.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import sqlite3
import sys
import time
import urllib.request
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from server import API_ORIGIN, USER_AGENT, _derive_lain_variants, _resolve_single_image  # noqa: E402


def _fetch_subjects_page(url: str, timeout: float = 10.0) -> dict | None:
    req = urllib.request.Request(
        url,
        headers={"User-Agent": USER_AGENT, "Accept": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            if getattr(resp, "status", 200) != 200:
                return None
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return None


def warm_all_anime_via_browse(
    archive_conn: sqlite3.Connection,
    cache_conn: sqlite3.Connection,
    *,
    workers: int = 4,
) -> int:
    """Harvest up to 100 real lain.bgm.tv anime covers per API call across all years."""
    years = [
        int(r[0])
        for r in archive_conn.execute(
            "SELECT DISTINCT air_year FROM subjects WHERE type = 2 AND air_year >= 1950 ORDER BY air_year DESC"
        )
    ]
    existing = {
        int(row[0])
        for row in cache_conn.execute("SELECT id FROM image_cache WHERE kind = 'subjects' AND large != ''")
    }
    print(f"[warm-images] bulk-browse: {len(years)} years to scan ({len(existing)} anime already cached)...", flush=True)

    saved_total = 0
    t0 = time.monotonic()

    def harvest_year(year: int) -> list[tuple[str, int, str, str, str, str, int]]:
        rows: list[tuple[str, int, str, str, str, str, int]] = []
        offset = 0
        limit = 100
        while offset < 10000:
            url = f"{API_ORIGIN}/v0/subjects?type=2&sort=date&year={year}&limit={limit}&offset={offset}"
            page = _fetch_subjects_page(url, timeout=12.0)
            if not page or not isinstance(page.get("data"), list):
                break
            items = page["data"]
            if not items:
                break
            now = int(time.time())
            for item in items:
                try:
                    sid = int(item.get("id") or 0)
                except (TypeError, ValueError):
                    continue
                if sid <= 0 or sid in existing:
                    continue
                raw_images = item.get("images")
                if not isinstance(raw_images, dict):
                    continue
                seed = (
                    raw_images.get("large")
                    or raw_images.get("common")
                    or raw_images.get("medium")
                    or raw_images.get("small")
                    or ""
                )
                variants = _derive_lain_variants(seed)
                if variants.get("large"):
                    rows.append(
                        (
                            "subjects",
                            sid,
                            variants["large"],
                            variants["common"],
                            variants["medium"],
                            variants["small"],
                            now,
                        )
                    )
            offset += len(items)
            total = int(page.get("total") or 0)
            if offset >= total:
                break
            time.sleep(0.05)
        return rows

    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        futs = {pool.submit(harvest_year, y): y for y in years}
        done_years = 0
        for fut in concurrent.futures.as_completed(futs):
            done_years += 1
            try:
                rows = fut.result()
            except Exception:
                rows = []
            if rows:
                cache_conn.executemany(
                    "INSERT OR REPLACE INTO image_cache(kind, id, large, common, medium, small, updated_at) VALUES (?,?,?,?,?,?,?)",
                    rows,
                )
                cache_conn.commit()
                for r in rows:
                    existing.add(r[1])
                saved_total += len(rows)
            if done_years % 10 == 0 or done_years == len(years):
                elapsed = time.monotonic() - t0
                print(
                    f"[warm-images] bulk-browse: {done_years}/{len(years)} years "
                    f"(+{saved_total} new covers, total cached={len(existing)}, {elapsed:.1f}s)",
                    flush=True,
                )
    return saved_total


def warm_kind(
    cache_conn: sqlite3.Connection,
    *,
    kind: str,
    ids: list[int],
    workers: int = 6,
    batch_size: int = 40,
    pause_seconds: float = 0.05,
) -> tuple[int, int]:
    existing = {
        int(row[0])
        for row in cache_conn.execute("SELECT id FROM image_cache WHERE kind = ?", (kind,))
    }
    missing = [iid for iid in ids if iid > 0 and iid not in existing]
    if not missing:
        print(f"[warm-images] {kind}: all {len(ids)} already cached", flush=True)
        return (0, 0)

    print(f"[warm-images] {kind}: warming {len(missing)}/{len(ids)} uncached IDs via HEAD 302...", flush=True)
    resolved_ok = 0
    resolved_total = 0
    t0 = time.monotonic()

    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        for start in range(0, len(missing), batch_size):
            chunk = missing[start : start + batch_size]
            futures = {pool.submit(_resolve_single_image, kind, iid, 2.5): iid for iid in chunk}
            rows: list[tuple[str, int, str, str, str, str, int]] = []
            now = int(time.time())
            for fut in concurrent.futures.as_completed(futures):
                iid = futures[fut]
                try:
                    variants = fut.result()
                except Exception:
                    variants = None
                if variants is None:
                    continue
                resolved_total += 1
                if variants.get("large"):
                    resolved_ok += 1
                rows.append(
                    (
                        kind,
                        iid,
                        variants.get("large", ""),
                        variants.get("common", ""),
                        variants.get("medium", ""),
                        variants.get("small", ""),
                        now,
                    )
                )
            if rows:
                cache_conn.executemany(
                    "INSERT OR REPLACE INTO image_cache(kind, id, large, common, medium, small, updated_at) VALUES (?,?,?,?,?,?,?)",
                    rows,
                )
                cache_conn.commit()
            if pause_seconds > 0:
                time.sleep(pause_seconds)
            if (start // batch_size + 1) % 10 == 0 or start + batch_size >= len(missing):
                elapsed = time.monotonic() - t0
                print(
                    f"[warm-images] {kind}: {min(start + batch_size, len(missing))}/{len(missing)} processed "
                    f"({resolved_ok} images cached, {elapsed:.1f}s)",
                    flush=True,
                )
    return (resolved_ok, resolved_total)


def main() -> int:
    parser = argparse.ArgumentParser(description="Warm image_cache for Bangumi Archive entries.")
    parser.add_argument("--archive-db", type=Path, default=Path("/var/lib/doki-bgm-archive/archive.db"))
    parser.add_argument("--cache-db", type=Path, default=Path("/var/lib/doki-bgm-archive/cache.db"))
    parser.add_argument("--all-anime", action="store_true", help="Bulk-harvest all dated anime covers via /v0/subjects")
    parser.add_argument("--subjects", type=int, default=4000, help="Top anime subjects fallback via HEAD 302")
    parser.add_argument("--persons", type=int, default=1500, help="Top studios & creators by collects")
    parser.add_argument("--characters", type=int, default=1500, help="Top characters by collects")
    parser.add_argument("--workers", type=int, default=6)
    args = parser.parse_args()

    aconn = sqlite3.connect(f"file:{args.archive_db}?mode=ro", uri=True, timeout=10.0)
    cconn = sqlite3.connect(str(args.cache_db), timeout=15.0)
    cconn.execute("PRAGMA journal_mode = WAL")
    cconn.execute("PRAGMA busy_timeout = 10000")

    try:
        if args.all_anime:
            warm_all_anime_via_browse(aconn, cconn, workers=min(args.workers, 4))

        # Fill any remaining airing/top/undated anime not returned by year browse
        airing_ids = [int(r[0]) for r in aconn.execute("SELECT subject_id FROM bgmlist_airing")]
        top_subj = [
            int(r[0])
            for r in aconn.execute(
                "SELECT id FROM subjects WHERE type = 2 AND nsfw = 0 ORDER BY heat DESC LIMIT ?",
                (args.subjects,),
            )
        ]
        seen: set[int] = set()
        subject_ids = [i for i in (airing_ids + top_subj) if not (i in seen or seen.add(i))]

        top_studios = [
            int(r[0])
            for r in aconn.execute(
                "SELECT id FROM persons WHERE type = 2 ORDER BY collects DESC, id ASC LIMIT ?",
                (min(args.persons, 600),),
            )
        ]
        top_people = [
            int(r[0])
            for r in aconn.execute("SELECT id FROM persons ORDER BY collects DESC LIMIT ?", (args.persons,))
        ]
        seen_p: set[int] = set()
        person_ids = [i for i in (top_studios + top_people) if not (i in seen_p or seen_p.add(i))][: args.persons]

        char_ids = [
            int(r[0])
            for r in aconn.execute("SELECT id FROM characters ORDER BY collects DESC LIMIT ?", (args.characters,))
        ]

        warm_kind(cconn, kind="subjects", ids=subject_ids, workers=args.workers)
        warm_kind(cconn, kind="persons", ids=person_ids, workers=args.workers)
        warm_kind(cconn, kind="characters", ids=char_ids, workers=args.workers)
    finally:
        aconn.close()
        cconn.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
