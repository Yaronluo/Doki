#!/usr/bin/env python3
"""Build an immutable SQLite + FTS5 database from official bangumi/Archive dumps
and current bgmlist/bangumi-data airing schedules.

Streams directly from the official zip archive without unpacking 2 GB of raw
JSONL files to disk, builds into a staging file, and atomically replaces the
live archive database.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import sqlite3
import sys
import tempfile
import time
import urllib.request
import zipfile
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from mappings import load_common_mappings, platform_label
from wiki_parser import extract_infobox_aliases, extract_infobox_eps, parse_infobox


ARCHIVE_LATEST_URL = "https://raw.githubusercontent.com/bangumi/Archive/master/aux/latest.json"
BGMLIST_DATA_URLS = (
    "https://raw.githubusercontent.com/bangumi-data/bangumi-data/master/dist/data.json",
    "https://unpkg.com/bangumi-data@0.3/dist/data.json",
)
USER_AGENT = "doki-bgm-archive/1.0 (+https://github.com/bangumi/Archive)"
BATCH_SIZE = 5000


def log(msg: str) -> None:
    ts = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    print(f"[{ts}] {msg}", flush=True)


def fetch_json(url: str, timeout: float = 20.0) -> Any:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def download_file(url: str, dest: Path, timeout: float = 300.0) -> None:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp, dest.open("wb") as out:
        while True:
            chunk = resp.read(1024 * 1024)
            if not chunk:
                break
            out.write(chunk)


def normalize_date(raw: str | None) -> str:
    if not raw or not isinstance(raw, str):
        return ""
    s = raw.strip()
    m = re.match(r"^(\d{4})(?:-(\d{1,2})(?:-(\d{1,2}))?)?", s)
    if not m:
        return ""
    y = int(m.group(1))
    mo = int(m.group(2)) if m.group(2) else 0
    da = int(m.group(3)) if m.group(3) else 0
    if mo and da:
        return f"{y:04d}-{mo:02d}-{da:02d}"
    if mo:
        return f"{y:04d}-{mo:02d}"
    return f"{y:04d}"


def date_parts(norm_date: str) -> tuple[int, int]:
    if not norm_date:
        return (0, 0)
    parts = norm_date.split("-")
    try:
        y = int(parts[0])
        m = int(parts[1]) if len(parts) > 1 else 0
        return (y, m)
    except ValueError:
        return (0, 0)


def create_schema(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        PRAGMA journal_mode = OFF;
        PRAGMA synchronous = OFF;
        PRAGMA temp_store = MEMORY;
        PRAGMA cache_size = -65536;

        CREATE TABLE meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE label_map (
            kind TEXT NOT NULL,
            id INTEGER NOT NULL,
            label TEXT NOT NULL,
            PRIMARY KEY (kind, id)
        );

        CREATE TABLE subjects (
            id INTEGER PRIMARY KEY,
            type INTEGER NOT NULL,
            name TEXT NOT NULL,
            name_cn TEXT NOT NULL,
            platform TEXT NOT NULL,
            summary TEXT NOT NULL,
            date TEXT NOT NULL,
            air_year INTEGER NOT NULL,
            air_month INTEGER NOT NULL,
            nsfw INTEGER NOT NULL,
            eps INTEGER NOT NULL,
            score REAL NOT NULL,
            rank INTEGER NOT NULL,
            rating_total INTEGER NOT NULL,
            rating_count_json TEXT NOT NULL,
            wish INTEGER NOT NULL,
            collect INTEGER NOT NULL,
            doing INTEGER NOT NULL,
            on_hold INTEGER NOT NULL,
            dropped INTEGER NOT NULL,
            heat INTEGER NOT NULL,
            tags_json TEXT NOT NULL,
            meta_tags_json TEXT NOT NULL,
            infobox_json TEXT NOT NULL,
            aliases_text TEXT NOT NULL
        );

        CREATE TABLE subject_tags (
            subject_id INTEGER NOT NULL,
            tag TEXT NOT NULL,
            count INTEGER NOT NULL
        );

        CREATE TABLE subject_meta_tags (
            subject_id INTEGER NOT NULL,
            tag TEXT NOT NULL
        );

        CREATE TABLE episodes (
            id INTEGER PRIMARY KEY,
            subject_id INTEGER NOT NULL,
            type INTEGER NOT NULL,
            sort REAL NOT NULL,
            ep REAL,
            name TEXT NOT NULL,
            name_cn TEXT NOT NULL,
            airdate TEXT NOT NULL,
            duration TEXT NOT NULL,
            desc TEXT NOT NULL,
            disc INTEGER NOT NULL
        );

        CREATE TABLE persons (
            id INTEGER PRIMARY KEY,
            type INTEGER NOT NULL,
            name TEXT NOT NULL,
            name_cn TEXT NOT NULL,
            career_json TEXT NOT NULL,
            summary TEXT NOT NULL,
            infobox_json TEXT NOT NULL,
            aliases_text TEXT NOT NULL,
            comments INTEGER NOT NULL,
            collects INTEGER NOT NULL
        );

        CREATE TABLE characters (
            id INTEGER PRIMARY KEY,
            role INTEGER NOT NULL,
            name TEXT NOT NULL,
            name_cn TEXT NOT NULL,
            summary TEXT NOT NULL,
            infobox_json TEXT NOT NULL,
            aliases_text TEXT NOT NULL DEFAULT '',
            comments INTEGER NOT NULL,
            collects INTEGER NOT NULL
        );

        CREATE TABLE subject_relations (
            subject_id INTEGER NOT NULL,
            related_subject_id INTEGER NOT NULL,
            relation_type INTEGER NOT NULL,
            sort_order INTEGER NOT NULL
        );

        CREATE TABLE subject_persons (
            subject_id INTEGER NOT NULL,
            person_id INTEGER NOT NULL,
            position INTEGER NOT NULL,
            appear_eps TEXT NOT NULL
        );

        CREATE TABLE subject_characters (
            subject_id INTEGER NOT NULL,
            character_id INTEGER NOT NULL,
            role_type INTEGER NOT NULL,
            sort_order INTEGER NOT NULL
        );

        CREATE TABLE person_characters (
            person_id INTEGER NOT NULL,
            subject_id INTEGER NOT NULL,
            character_id INTEGER NOT NULL,
            summary TEXT NOT NULL
        );

        CREATE TABLE bgmlist_airing (
            subject_id INTEGER PRIMARY KEY,
            weekday INTEGER NOT NULL,
            begin TEXT NOT NULL,
            broadcast TEXT NOT NULL
        );

        CREATE VIRTUAL TABLE subjects_fts USING fts5(
            name,
            name_cn,
            aliases,
            tags,
            content='subjects',
            content_rowid='id',
            tokenize='trigram'
        );

        CREATE VIRTUAL TABLE persons_fts USING fts5(
            name,
            name_cn,
            aliases,
            content='persons',
            content_rowid='id',
            tokenize='trigram'
        );

        CREATE VIRTUAL TABLE characters_fts USING fts5(
            name,
            name_cn,
            aliases,
            content='characters',
            content_rowid='id',
            tokenize='trigram'
        );
        """
    )


def create_indexes(conn: sqlite3.Connection) -> None:
    log("Creating SQLite indexes and FTS5 trigram indexes...")
    conn.executescript(
        """
        CREATE INDEX idx_subjects_type_rank ON subjects(type, nsfw, rank) WHERE rank > 0;
        CREATE INDEX idx_subjects_type_heat ON subjects(type, nsfw, heat DESC);
        CREATE INDEX idx_subjects_type_score ON subjects(type, nsfw, score DESC, rating_total DESC);
        CREATE INDEX idx_subjects_type_date ON subjects(type, nsfw, date DESC, id DESC);
        CREATE INDEX idx_subjects_type_ym ON subjects(type, nsfw, air_year, air_month, date DESC);
        CREATE INDEX idx_subject_tags_tag ON subject_tags(tag, subject_id);
        CREATE INDEX idx_subject_meta_tags_tag ON subject_meta_tags(tag, subject_id);
        CREATE INDEX idx_episodes_subject ON episodes(subject_id, type, sort, id);
        CREATE INDEX idx_subject_relations_src ON subject_relations(subject_id, sort_order);
        CREATE INDEX idx_subject_persons_subj ON subject_persons(subject_id);
        CREATE INDEX idx_subject_persons_person ON subject_persons(person_id);
        CREATE INDEX idx_subject_characters_subj ON subject_characters(subject_id, role_type, sort_order);
        CREATE INDEX idx_subject_characters_char ON subject_characters(character_id);
        CREATE INDEX idx_person_characters_person ON person_characters(person_id);
        CREATE INDEX idx_person_characters_char ON person_characters(character_id);
        CREATE INDEX idx_person_characters_subj_char ON person_characters(subject_id, character_id);
        CREATE INDEX idx_persons_collects ON persons(collects DESC, id ASC);
        CREATE INDEX idx_characters_collects ON characters(collects DESC, id ASC);

        INSERT INTO subjects_fts(rowid, name, name_cn, aliases, tags)
        SELECT id, name, name_cn, aliases_text, meta_tags_json
        FROM subjects
        WHERE type = 2;

        INSERT INTO persons_fts(rowid, name, name_cn, aliases)
        SELECT id, name, name_cn, aliases_text
        FROM persons;

        INSERT INTO characters_fts(rowid, name, name_cn, aliases)
        SELECT id, name, name_cn, aliases_text
        FROM characters;
        """
    )
    conn.execute("ANALYZE")


def _extract_person_cn_name(infobox: list[dict[str, Any]]) -> str:
    for key in ("简体中文名", "中文名"):
        for item in infobox:
            if item.get("key") == key and isinstance(item.get("value"), str):
                val = item["value"].strip()
                if val:
                    return val
    return ""


def parse_bgmlist_weekday(begin: str | None, broadcast: str | None) -> int | None:
    """Return Bangumi weekday id (1=Mon .. 7=Sun) in JST/CST broadcast calendar."""
    candidate = ""
    if broadcast and isinstance(broadcast, str):
        parts = broadcast.split("/")
        if len(parts) >= 2 and parts[1]:
            candidate = parts[1]
    if not candidate and begin and isinstance(begin, str):
        candidate = begin
    if not candidate:
        return None
    try:
        iso = candidate.replace("Z", "+00:00")
        parsed = dt.datetime.fromisoformat(iso)
        jst = parsed.astimezone(dt.timezone(dt.timedelta(hours=9)))
        return jst.isoweekday()  # 1=Mon .. 7=Sun
    except Exception:
        return None


def load_bgmlist_airing(conn: sqlite3.Connection, anime_ids: set[int], offline: bool = False) -> int:
    if offline:
        return 0
    payload = None
    for url in BGMLIST_DATA_URLS:
        try:
            payload = fetch_json(url, timeout=25.0)
            if isinstance(payload, dict) and isinstance(payload.get("items"), list):
                break
        except Exception:
            continue
    if not payload:
        log("Warning: could not fetch bgmlist/bangumi-data; skipping airing table")
        return 0

    now_utc = dt.datetime.now(dt.timezone.utc)
    cutoff_start = now_utc - dt.timedelta(days=200)
    rows: list[tuple[int, int, str, str]] = []
    seen: set[int] = set()
    for item in payload.get("items", []):
        if not isinstance(item, dict):
            continue
        end_raw = item.get("end") or ""
        if end_raw:
            try:
                end_dt = dt.datetime.fromisoformat(end_raw.replace("Z", "+00:00"))
                if end_dt < now_utc - dt.timedelta(days=7):
                    continue
            except Exception:
                pass
        begin_raw = item.get("begin") or ""
        if not begin_raw:
            continue
        try:
            begin_dt = dt.datetime.fromisoformat(begin_raw.replace("Z", "+00:00"))
            if begin_dt > now_utc + dt.timedelta(days=21):
                continue
            if not end_raw and begin_dt < cutoff_start:
                continue
        except Exception:
            continue

        bgm_id: int | None = None
        for site in item.get("sites") or []:
            if isinstance(site, dict) and site.get("site") == "bangumi":
                try:
                    bgm_id = int(site.get("id"))
                    break
                except (TypeError, ValueError):
                    pass
        if not bgm_id or bgm_id in seen or (anime_ids and bgm_id not in anime_ids):
            continue
        weekday = parse_bgmlist_weekday(begin_raw, item.get("broadcast"))
        if not weekday:
            continue
        seen.add(bgm_id)
        rows.append((bgm_id, weekday, begin_raw, item.get("broadcast") or ""))

    if rows:
        conn.executemany(
            "INSERT OR REPLACE INTO bgmlist_airing(subject_id, weekday, begin, broadcast) VALUES (?, ?, ?, ?)",
            rows,
        )
    return len(rows)


def build_archive_db(
    zip_path: Path,
    output_db: Path,
    archive_version: str = "",
    offline: bool = False,
) -> dict[str, int]:
    t0 = time.monotonic()
    maps = load_common_mappings(offline=offline)
    platforms = maps["platforms"]

    output_db.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".archive-build-", suffix=".db", dir=str(output_db.parent))
    os.close(fd)
    staging_db = Path(tmp_name)

    stats: dict[str, int] = {}
    anime_ids: set[int] = set()
    kept_subject_ids: set[int] = set()
    episode_counts: dict[int, int] = {}

    try:
        conn = sqlite3.connect(str(staging_db))
        create_schema(conn)

        # Store ID->label lookup tables in DB for server.py
        label_rows: list[tuple[str, int, str]] = []
        for k, v in maps["relations"].items():
            label_rows.append(("relation", int(k), v))
        for k, v in maps["staffs"].items():
            label_rows.append(("staff", int(k), v))
        for k, v in maps["character_roles"].items():
            label_rows.append(("char_role", int(k), v))
        conn.executemany("INSERT OR REPLACE INTO label_map(kind, id, label) VALUES (?, ?, ?)", label_rows)

        with zipfile.ZipFile(zip_path, "r") as zf:
            names = set(zf.namelist())

            # 1. Stream subjects: keep full data for anime (type=2), lightweight rows for other types
            #    so cross-media cast/credits (games, live-action) preserve exact subject_type & names.
            log("Ingesting subject.jsonlines...")
            subj_batch: list[tuple[Any, ...]] = []
            tag_batch: list[tuple[int, str, int]] = []
            meta_tag_batch: list[tuple[int, str]] = []
            subj_count = 0
            anime_count = 0
            if "subject.jsonlines" in names:
                with zf.open("subject.jsonlines") as fh:
                    for raw_line in fh:
                        if not raw_line.strip():
                            continue
                        obj = json.loads(raw_line)
                        sid = int(obj["id"])
                        stype = int(obj.get("type") or 0)
                        name = str(obj.get("name") or "")
                        name_cn = str(obj.get("name_cn") or "")
                        plat = platform_label(stype, obj.get("platform"), platforms)
                        norm_date = normalize_date(obj.get("date"))
                        ayear, amonth = date_parts(norm_date)
                        nsfw = 1 if obj.get("nsfw") else 0
                        score = float(obj.get("score") or 0.0)
                        rank = int(obj.get("rank") or 0)

                        kept_subject_ids.add(sid)
                        subj_count += 1

                        if stype == 2:
                            anime_ids.add(sid)
                            anime_count += 1
                            summary = str(obj.get("summary") or "")
                            infobox = parse_infobox(obj.get("infobox"))
                            aliases = extract_infobox_aliases(infobox)
                            eps = extract_infobox_eps(infobox)
                            score_details = obj.get("score_details") or {}
                            if not isinstance(score_details, dict):
                                score_details = {}
                            clean_counts = {str(k): int(v) for k, v in score_details.items() if isinstance(v, (int, float))}
                            rating_total = sum(clean_counts.values())
                            fav = obj.get("favorite") or {}
                            wish = int(fav.get("wish") or 0)
                            collect = int(fav.get("done") or 0)
                            doing = int(fav.get("doing") or 0)
                            on_hold = int(fav.get("on_hold") or 0)
                            dropped = int(fav.get("dropped") or 0)
                            heat = wish + collect + doing + on_hold + dropped

                            raw_tags = obj.get("tags") or []
                            clean_tags = []
                            seen_tags: set[str] = set()
                            for t in raw_tags:
                                if isinstance(t, dict) and t.get("name"):
                                    tname = str(t["name"]).strip()
                                    tcount = int(t.get("count") or 0)
                                    if tname and tname not in seen_tags:
                                        seen_tags.add(tname)
                                        clean_tags.append({"name": tname, "count": tcount})
                                        tag_batch.append((sid, tname, tcount))
                            raw_meta_tags = [str(m).strip() for m in (obj.get("meta_tags") or []) if str(m).strip()]
                            seen_mt: set[str] = set()
                            clean_mt = []
                            for mt in raw_meta_tags:
                                if mt not in seen_mt:
                                    seen_mt.add(mt)
                                    clean_mt.append(mt)
                                    meta_tag_batch.append((sid, mt))
                                    if mt not in seen_tags:
                                        seen_tags.add(mt)
                                        tag_batch.append((sid, mt, 0))

                            subj_batch.append(
                                (
                                    sid, stype, name, name_cn, plat, summary, norm_date,
                                    ayear, amonth, nsfw, eps, score, rank, rating_total,
                                    json.dumps(clean_counts, separators=(",", ":")),
                                    wish, collect, doing, on_hold, dropped, heat,
                                    json.dumps(clean_tags, ensure_ascii=False, separators=(",", ":")),
                                    json.dumps(clean_mt, ensure_ascii=False, separators=(",", ":")),
                                    json.dumps(infobox, ensure_ascii=False, separators=(",", ":")),
                                    " ".join(aliases),
                                )
                            )
                        else:
                            # Lightweight non-anime row for cross-media credits/relations
                            subj_batch.append(
                                (
                                    sid, stype, name, name_cn, plat, "", norm_date,
                                    ayear, amonth, nsfw, 0, score, rank, 0, "{}",
                                    0, 0, 0, 0, 0, 0, "[]", "[]", "[]", "",
                                )
                            )

                        if len(subj_batch) >= BATCH_SIZE:
                            conn.executemany(
                                "INSERT OR REPLACE INTO subjects VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                                subj_batch,
                            )
                            subj_batch.clear()
                        if len(tag_batch) >= BATCH_SIZE * 4:
                            conn.executemany("INSERT INTO subject_tags VALUES (?,?,?)", tag_batch)
                            tag_batch.clear()
                        if len(meta_tag_batch) >= BATCH_SIZE * 4:
                            conn.executemany("INSERT INTO subject_meta_tags VALUES (?,?)", meta_tag_batch)
                            meta_tag_batch.clear()

                if subj_batch:
                    conn.executemany(
                        "INSERT OR REPLACE INTO subjects VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                        subj_batch,
                    )
                if tag_batch:
                    conn.executemany("INSERT INTO subject_tags VALUES (?,?,?)", tag_batch)
                if meta_tag_batch:
                    conn.executemany("INSERT INTO subject_meta_tags VALUES (?,?)", meta_tag_batch)
            stats["subjects_total"] = subj_count
            stats["subjects_anime"] = anime_count
            log(f"  subjects: {subj_count} total ({anime_count} anime)")

            # 2. Stream episodes (anime only)
            log("Ingesting episode.jsonlines (anime)...")
            ep_batch: list[tuple[Any, ...]] = []
            ep_count = 0
            if "episode.jsonlines" in names:
                with zf.open("episode.jsonlines") as fh:
                    for raw_line in fh:
                        if not raw_line.strip():
                            continue
                        obj = json.loads(raw_line)
                        sid = int(obj.get("subject_id") or 0)
                        if sid not in anime_ids:
                            continue
                        etype = int(obj.get("type") or 0)
                        if etype == 0:
                            episode_counts[sid] = episode_counts.get(sid, 0) + 1
                        sort_val = float(obj.get("sort") or 0)
                        ep_val = obj.get("ep")
                        ep_num = float(ep_val) if ep_val is not None else sort_val
                        ep_batch.append(
                            (
                                int(obj["id"]),
                                sid,
                                etype,
                                sort_val,
                                ep_num,
                                str(obj.get("name") or ""),
                                str(obj.get("name_cn") or ""),
                                str(obj.get("airdate") or ""),
                                str(obj.get("duration") or ""),
                                str(obj.get("description") or ""),
                                int(obj.get("disc") or 0),
                            )
                        )
                        ep_count += 1
                        if len(ep_batch) >= BATCH_SIZE:
                            conn.executemany("INSERT OR REPLACE INTO episodes VALUES (?,?,?,?,?,?,?,?,?,?,?)", ep_batch)
                            ep_batch.clear()
                if ep_batch:
                    conn.executemany("INSERT OR REPLACE INTO episodes VALUES (?,?,?,?,?,?,?,?,?,?,?)", ep_batch)
            # Backfill eps count where infobox omitted |话数=
            if episode_counts:
                conn.executemany(
                    "UPDATE subjects SET eps = ? WHERE id = ? AND eps = 0",
                    [(cnt, sid) for sid, cnt in episode_counts.items()],
                )
            stats["episodes_anime"] = ep_count
            log(f"  episodes: {ep_count}")

            # 3. Stream persons (all, ~75MB JSONL)
            log("Ingesting person.jsonlines...")
            p_batch: list[tuple[Any, ...]] = []
            p_count = 0
            if "person.jsonlines" in names:
                with zf.open("person.jsonlines") as fh:
                    for raw_line in fh:
                        if not raw_line.strip():
                            continue
                        obj = json.loads(raw_line)
                        infobox = parse_infobox(obj.get("infobox"))
                        aliases = extract_infobox_aliases(infobox)
                        name_cn = _extract_person_cn_name(infobox)
                        career = [str(c) for c in (obj.get("career") or []) if c]
                        p_batch.append(
                            (
                                int(obj["id"]),
                                int(obj.get("type") or 1),
                                str(obj.get("name") or ""),
                                name_cn,
                                json.dumps(career, ensure_ascii=False, separators=(",", ":")),
                                str(obj.get("summary") or ""),
                                json.dumps(infobox, ensure_ascii=False, separators=(",", ":")),
                                " ".join(aliases),
                                int(obj.get("comments") or 0),
                                int(obj.get("collects") or 0),
                            )
                        )
                        p_count += 1
                        if len(p_batch) >= BATCH_SIZE:
                            conn.executemany("INSERT OR REPLACE INTO persons VALUES (?,?,?,?,?,?,?,?,?,?)", p_batch)
                            p_batch.clear()
                if p_batch:
                    conn.executemany("INSERT OR REPLACE INTO persons VALUES (?,?,?,?,?,?,?,?,?,?)", p_batch)
            stats["persons"] = p_count
            log(f"  persons: {p_count}")

            # 4. Stream subject-characters (anime only) and collect referenced character IDs
            log("Ingesting subject-characters.jsonlines (anime)...")
            sc_batch: list[tuple[int, int, int, int]] = []
            sc_count = 0
            anime_char_ids: set[int] = set()
            if "subject-characters.jsonlines" in names:
                with zf.open("subject-characters.jsonlines") as fh:
                    for raw_line in fh:
                        if not raw_line.strip():
                            continue
                        obj = json.loads(raw_line)
                        sid = int(obj.get("subject_id") or 0)
                        if sid not in anime_ids:
                            continue
                        cid = int(obj.get("character_id") or 0)
                        anime_char_ids.add(cid)
                        sc_batch.append((sid, cid, int(obj.get("type") or 0), int(obj.get("order") or 0)))
                        sc_count += 1
                        if len(sc_batch) >= BATCH_SIZE * 2:
                            conn.executemany("INSERT INTO subject_characters VALUES (?,?,?,?)", sc_batch)
                            sc_batch.clear()
                if sc_batch:
                    conn.executemany("INSERT INTO subject_characters VALUES (?,?,?,?)", sc_batch)
            stats["subject_characters"] = sc_count
            log(f"  subject_characters: {sc_count} ({len(anime_char_ids)} unique characters)")

            # 5. Stream person-characters (all rows touching anime subjects OR anime characters so
            #    character cast counts across games/live-action stay 100% accurate!)
            log("Ingesting person-characters.jsonlines...")
            pc_batch: list[tuple[int, int, int, str]] = []
            pc_count = 0
            if "person-characters.jsonlines" in names:
                with zf.open("person-characters.jsonlines") as fh:
                    for raw_line in fh:
                        if not raw_line.strip():
                            continue
                        obj = json.loads(raw_line)
                        sid = int(obj.get("subject_id") or 0)
                        cid = int(obj.get("character_id") or 0)
                        if sid not in anime_ids and cid not in anime_char_ids:
                            continue
                        anime_char_ids.add(cid)
                        pc_batch.append((int(obj.get("person_id") or 0), sid, cid, str(obj.get("summary") or "")))
                        pc_count += 1
                        if len(pc_batch) >= BATCH_SIZE * 2:
                            conn.executemany("INSERT INTO person_characters VALUES (?,?,?,?)", pc_batch)
                            pc_batch.clear()
                if pc_batch:
                    conn.executemany("INSERT INTO person_characters VALUES (?,?,?,?)", pc_batch)
            stats["person_characters"] = pc_count
            log(f"  person_characters: {pc_count}")

            # 6. Stream characters (referenced by anime or person-characters)
            log("Ingesting character.jsonlines (anime-linked)...")
            c_batch: list[tuple[Any, ...]] = []
            c_count = 0
            if "character.jsonlines" in names:
                with zf.open("character.jsonlines") as fh:
                    for raw_line in fh:
                        if not raw_line.strip():
                            continue
                        obj = json.loads(raw_line)
                        cid = int(obj["id"])
                        if anime_char_ids and cid not in anime_char_ids:
                            continue
                        infobox = parse_infobox(obj.get("infobox"))
                        aliases = extract_infobox_aliases(infobox)
                        name_cn = _extract_person_cn_name(infobox)
                        c_batch.append(
                            (
                                cid,
                                int(obj.get("role") or 1),
                                str(obj.get("name") or ""),
                                name_cn,
                                str(obj.get("summary") or ""),
                                json.dumps(infobox, ensure_ascii=False, separators=(",", ":")),
                                " ".join(aliases),
                                int(obj.get("comments") or 0),
                                int(obj.get("collects") or 0),
                            )
                        )
                        c_count += 1
                        if len(c_batch) >= BATCH_SIZE:
                            conn.executemany("INSERT OR REPLACE INTO characters VALUES (?,?,?,?,?,?,?,?,?)", c_batch)
                            c_batch.clear()
                if c_batch:
                    conn.executemany("INSERT OR REPLACE INTO characters VALUES (?,?,?,?,?,?,?,?,?)", c_batch)
            stats["characters"] = c_count
            log(f"  characters: {c_count}")

            # 7. Stream subject-relations (source is anime)
            log("Ingesting subject-relations.jsonlines (anime)...")
            sr_batch: list[tuple[int, int, int, int]] = []
            sr_count = 0
            if "subject-relations.jsonlines" in names:
                with zf.open("subject-relations.jsonlines") as fh:
                    for raw_line in fh:
                        if not raw_line.strip():
                            continue
                        obj = json.loads(raw_line)
                        sid = int(obj.get("subject_id") or 0)
                        if sid not in anime_ids:
                            continue
                        sr_batch.append(
                            (
                                sid,
                                int(obj.get("related_subject_id") or 0),
                                int(obj.get("relation_type") or 99),
                                int(obj.get("order") or 0),
                            )
                        )
                        sr_count += 1
                        if len(sr_batch) >= BATCH_SIZE * 2:
                            conn.executemany("INSERT INTO subject_relations VALUES (?,?,?,?)", sr_batch)
                            sr_batch.clear()
                if sr_batch:
                    conn.executemany("INSERT INTO subject_relations VALUES (?,?,?,?)", sr_batch)
            stats["subject_relations"] = sr_count
            log(f"  subject_relations: {sr_count}")

            # 8. Stream subject-persons (anime subjects)
            log("Ingesting subject-persons.jsonlines (anime)...")
            sp_batch: list[tuple[int, int, int, str]] = []
            sp_count = 0
            if "subject-persons.jsonlines" in names:
                with zf.open("subject-persons.jsonlines") as fh:
                    for raw_line in fh:
                        if not raw_line.strip():
                            continue
                        obj = json.loads(raw_line)
                        sid = int(obj.get("subject_id") or 0)
                        if sid not in anime_ids:
                            continue
                        sp_batch.append(
                            (
                                sid,
                                int(obj.get("person_id") or 0),
                                int(obj.get("position") or 0),
                                str(obj.get("appear_eps") or ""),
                            )
                        )
                        sp_count += 1
                        if len(sp_batch) >= BATCH_SIZE * 2:
                            conn.executemany("INSERT INTO subject_persons VALUES (?,?,?,?)", sp_batch)
                            sp_batch.clear()
                if sp_batch:
                    conn.executemany("INSERT INTO subject_persons VALUES (?,?,?,?)", sp_batch)
            stats["subject_persons"] = sp_count
            log(f"  subject_persons: {sp_count}")

        # 9. Load bgmlist current airing schedule for /calendar fallback
        stats["bgmlist_airing"] = load_bgmlist_airing(conn, anime_ids, offline=offline)
        log(f"  bgmlist_airing: {stats['bgmlist_airing']}")

        create_indexes(conn)

        meta_rows = [
            ("archive_version", archive_version or zip_path.name),
            ("built_at", dt.datetime.now(dt.timezone.utc).isoformat()),
            ("stats_json", json.dumps(stats, separators=(",", ":"))),
        ]
        conn.executemany("INSERT OR REPLACE INTO meta(key, value) VALUES (?, ?)", meta_rows)
        conn.commit()
        conn.close()

        os.chmod(staging_db, 0o644)
        os.replace(staging_db, output_db)
        elapsed = time.monotonic() - t0
        size_mb = output_db.stat().st_size / (1024 * 1024)
        log(f"Done! Built {output_db} ({size_mb:.1f} MB) in {elapsed:.1f}s")
        return stats
    except Exception:
        if staging_db.exists():
            try:
                staging_db.unlink()
            except OSError:
                pass
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description="Ingest bangumi/Archive dump into SQLite+FTS5.")
    parser.add_argument("--zip", type=Path, default=None, help="Existing local dump.zip path (skip download)")
    parser.add_argument("--output", type=Path, required=True, help="Output SQLite DB path")
    parser.add_argument("--offline", action="store_true", help="Skip network calls to bangumi/common and bgmlist")
    parser.add_argument("--keep-zip", action="store_true", help="Keep downloaded temporary zip")
    args = parser.parse_args()

    zip_path = args.zip
    temp_zip: Path | None = None
    version = ""
    if zip_path is None:
        log(f"Checking latest dump at {ARCHIVE_LATEST_URL}...")
        latest = fetch_json(ARCHIVE_LATEST_URL)
        download_url = latest["browser_download_url"]
        version = latest.get("name") or Path(download_url).name
        log(f"Downloading {version} ({int(latest.get('size') or 0) / 1024 / 1024:.1f} MB)...")
        args.output.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp_zip_name = tempfile.mkstemp(prefix=".bgm-dump-", suffix=".zip", dir=str(args.output.parent))
        os.close(fd)
        temp_zip = Path(tmp_zip_name)
        download_file(download_url, temp_zip)
        zip_path = temp_zip
    else:
        version = zip_path.name

    try:
        build_archive_db(zip_path, args.output, archive_version=version, offline=args.offline)
    finally:
        if temp_zip and not args.keep_zip and temp_zip.exists():
            try:
                temp_zip.unlink()
            except OSError:
                pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
