#!/usr/bin/env python3
"""Bangumi /v0/* + /calendar + /p1/* compatible local Archive SQLite/FTS5
and persistent disk-cache HTTP origin server for Doki.

Pure Python 3 stdlib (zero third-party dependencies).
"""

from __future__ import annotations

import argparse
import concurrent.futures
import datetime as dt
import hmac
import http.client
import json
import os
import re
import signal
import sqlite3
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any


USER_AGENT = "doki-bgm-archive/1.0 (+https://github.com/bangumi/Archive)"
API_ORIGIN = "https://api.bgm.tv"
NEXT_ORIGIN = "https://next.bgm.tv"

WEEKDAY_META = {
    1: {"id": 1, "en": "Mon", "cn": "星期一", "ja": "月曜日"},
    2: {"id": 2, "en": "Tue", "cn": "星期二", "ja": "火曜日"},
    3: {"id": 3, "en": "Wed", "cn": "星期三", "ja": "水曜日"},
    4: {"id": 4, "en": "Thu", "cn": "星期四", "ja": "木曜日"},
    5: {"id": 5, "en": "Fri", "cn": "星期五", "ja": "金曜日"},
    6: {"id": 6, "en": "Sat", "cn": "星期六", "ja": "土曜日"},
    7: {"id": 7, "en": "Sun", "cn": "星期日", "ja": "日曜日"},
}

_OP_RE = re.compile(r"^(>=|<=|>|<|=)?\s*(.+)$")
_SUBJ_RE = re.compile(r"^/v0/subjects/(\d+)/?$")
_SUBJ_SUB_RE = re.compile(r"^/v0/subjects/(\d+)/(subjects|characters|persons)/?$")
_PERSON_RE = re.compile(r"^/v0/persons/(\d+)/?$")
_PERSON_SUB_RE = re.compile(r"^/v0/persons/(\d+)/(subjects|characters)/?$")
_CHAR_RE = re.compile(r"^/v0/characters/(\d+)/?$")
_CHAR_SUB_RE = re.compile(r"^/v0/characters/(\d+)/(subjects|persons)/?$")
_PRIVATE_RE = re.compile(r"^/(v0/me|v0/users/|login|oauth/|demo/|FollowTheRabbit|signup/)")


# Common Simplified Chinese -> Japanese Kanji/Shinjitai mappings so searching
# Simplified names (e.g. "高桥李依", "早见沙织", "丰崎爱生", "泽城美雪") matches
# Bangumi archive records whose primary name uses Japanese Kanji ("高橋李依").
_SIMP_TO_JP_KANJI = str.maketrans({
    "桥": "橋", "泽": "沢", "丰": "豊", "爱": "愛", "见": "見", "织": "織",
    "樱": "櫻", "东": "東", "种": "種", "黑": "黒", "濑": "瀬", "钉": "釘",
    "宫": "宮", "冈": "岡", "祯": "禎", "岛": "島", "长": "長", "铃": "鈴",
    "齐": "斉", "斋": "斎", "关": "関", "诹": "諏", "访": "訪", "润": "潤",
    "绿": "緑", "鸟": "鳥", "细": "細", "户": "戸", "仓": "倉", "绫": "綾",
    "丽": "麗", "头": "頭", "纱": "紗", "绪": "緒", "广": "広", "龙": "竜",
    "华": "華", "亚": "亜", "圣": "聖", "阳": "陽", "实": "実", "绘": "絵",
    "惠": "恵", "荣": "栄", "贵": "貴", "诚": "誠", "达": "達", "进": "進",
    "辽": "遼", "优": "優", "贤": "賢", "聪": "聰", "兰": "蘭", "叶": "葉",
    "梦": "夢", "蓝": "藍", "苏": "蘇", "莲": "蓮", "风": "風", "飞": "飛",
    "马": "馬", "鹤": "鶴", "鸣": "鳴", "滨": "浜", "边": "辺", "泷": "滝",
    "渊": "淵", "赖": "頼", "冢": "塚", "国": "國", "乐": "楽", "响": "響",
    "辉": "輝", "艺": "芸", "园": "園", "圆": "円", "帅": "帥", "庆": "慶",
    "应": "応", "怀": "懐", "宪": "憲", "戏": "戯", "战": "戦", "晓": "暁",
    "机": "機", "树": "樹", "步": "歩", "气": "気", "满": "満", "灵": "霊",
    "烧": "焼", "电": "電", "畅": "暢", "穗": "穂", "笃": "篤", "纯": "純",
    "纪": "紀", "纸": "紙", "纹": "紋", "纳": "納", "纵": "縦", "统": "統",
    "绚": "絢", "继": "継", "维": "維", "绮": "綺", "胜": "勝", "腾": "騰",
    "兴": "興", "节": "節", "苍": "蒼", "范": "範", "药": "薬", "莹": "蛍",
    "藏": "蔵", "补": "補", "观": "観", "觉": "覚", "览": "覧", "译": "訳",
    "诗": "詩", "语": "語", "诸": "諸", "诺": "諾", "谋": "謀", "谢": "謝",
    "谨": "謹", "谦": "謙", "谭": "譚", "贞": "貞", "贺": "賀", "资": "資",
    "赛": "賽", "赞": "賛", "跃": "躍", "车": "車", "轩": "軒", "转": "転",
    "轮": "輪", "轻": "軽", "辅": "輔", "辈": "輩", "远": "遠", "连": "連",
    "迟": "遅", "邻": "隣", "郑": "鄭", "针": "針", "钟": "鐘", "钦": "欽",
    "钧": "鈞", "银": "銀", "铸": "鋳", "铭": "銘", "锐": "鋭", "错": "錯",
    "锦": "錦", "锡": "錫", "镇": "鎮", "镜": "鏡", "门": "門", "闪": "閃",
    "问": "問", "闲": "閑", "间": "間", "闻": "聞", "阁": "閣", "阴": "陰",
    "阵": "陣", "阶": "階", "陆": "陸", "陈": "陳", "隐": "隠", "难": "難",
    "雏": "雛", "云": "雲", "雾": "霧", "霸": "覇", "页": "頁", "顺": "順",
    "须": "須", "颂": "頌", "顽": "頑", "顿": "頓", "顾": "顧", "领": "領",
    "颖": "穎", "颜": "顔", "飒": "颯", "飘": "飄", "驰": "馳", "驱": "駆",
    "驻": "駐", "驹": "駒", "驾": "駕", "骏": "駿", "骑": "騎", "验": "験",
    "鱼": "魚", "鲁": "魯", "鲜": "鮮", "鲤": "鯉", "鸭": "鴨", "鸿": "鴻",
    "鹅": "鵝", "鹊": "鵲", "鹏": "鵬", "鹰": "鷹", "默": "黙", "龟": "亀",
    "宽": "寛", "汤": "湯", "游": "遊", "张": "張", "强": "強", "弹": "弾",
    "归": "帰", "录": "録", "彻": "徹", "后": "後", "德": "徳", "惊": "驚",
    "护": "護", "报": "報", "择": "択", "无": "無", "时": "時", "曾": "曽",
    "术": "術", "杨": "楊", "枪": "槍", "枫": "楓", "标": "標", "栋": "棟",
    "样": "様", "洁": "潔", "涉": "渉", "涌": "湧", "涛": "濤", "溪": "渓",
    "热": "熱", "焕": "煥", "猎": "猟", "玛": "瑪", "环": "環", "现": "現",
    "稻": "稲", "筱": "篠", "简": "簡", "红": "紅", "约": "約", "级": "級",
    "纷": "紛", "线": "線", "练": "練", "组": "組", "终": "終", "经": "経",
    "结": "結", "续": "続", "绯": "緋", "绵": "綿", "缘": "縁", "编": "編",
    "缓": "緩", "缅": "緬", "缚": "縛", "缨": "纓", "联": "聯", "萧": "蕭",
    "萨": "薩", "规": "規", "视": "視", "计": "計", "订": "訂", "认": "認",
    "讨": "討", "让": "譲", "训": "訓", "议": "議", "记": "記", "讲": "講",
    "许": "許", "论": "論", "设": "設", "证": "証", "评": "評", "识": "識",
    "词": "詞", "话": "話", "说": "説", "读": "読", "调": "調", "谈": "談",
    "贝": "貝", "负": "負", "贡": "貢", "财": "財", "质": "質", "赵": "趙",
    "迁": "遷", "迈": "邁", "释": "釈", "卫": "衛", "儿": "児", "单": "単",
    "卖": "売", "历": "歴", "压": "圧", "发": "発", "变": "変", "听": "聴",
    "严": "厳", "围": "囲", "图": "図", "坚": "堅", "增": "増", "处": "処",
    "备": "備", "复": "復", "岁": "歳", "带": "帯", "开": "開", "异": "異",
    "书": "書", "买": "買", "传": "伝", "创": "創", "刘": "劉", "剑": "剣",
    "剧": "劇", "动": "動", "务": "務", "勋": "勲", "劳": "労", "势": "勢",
    "劝": "勧", "协": "協", "孙": "孫", "宁": "寧", "导": "導", "师": "師",
    "亲": "親", "伟": "偉", "伦": "倫", "侦": "偵", "习": "習", "乡": "郷",
    "义": "義", "决": "決", "净": "浄", "凉": "涼", "减": "減", "凤": "鳳",
    "凯": "凱", "刚": "剛", "劲": "勁", "厂": "廠", "厅": "庁", "叹": "嘆",
    "启": "啓", "吴": "呉", "员": "員", "咏": "詠", "坛": "壇", "场": "場",
    "块": "塊", "夸": "誇", "夺": "奪", "奋": "奮", "奖": "奨", "姬": "姫",
    "娴": "嫻", "宠": "寵", "审": "審", "宾": "賓", "对": "対", "尔": "爾",
    "尧": "尭", "层": "層", "岂": "豈", "岗": "崗", "岭": "嶺", "库": "庫",
    "态": "態", "军": "軍", "农": "農", "冲": "沖", "养": "養", "兹": "茲",
    "储": "儲", "则": "則", "卷": "巻", "双": "双",
})
_SIMP_TO_TRAD_ZAWA = str.maketrans({"泽": "澤"})


def _keyword_cjk_variants(keyword: str) -> list[str]:
    """Return original keyword plus Japanese-kanji variant(s) if different."""
    variants = [keyword]
    jp = keyword.translate(_SIMP_TO_JP_KANJI)
    if jp != keyword and jp not in variants:
        variants.append(jp)
    if "泽" in keyword:
        alt = keyword.translate(_SIMP_TO_TRAD_ZAWA).translate(_SIMP_TO_JP_KANJI)
        # Keep 澤 variant in addition to 沢 (e.g. 花澤香菜 vs 沢城みゆき)
        alt2 = jp.replace("沢", "澤")
        for cand in (alt, alt2):
            if cand != keyword and cand not in variants:
                variants.append(cand)
    return variants


def _safe_int(val: Any, default: int, lo: int | None = None, hi: int | None = None) -> int:
    try:
        num = int(val)
    except (TypeError, ValueError):
        return default
    if lo is not None and num < lo:
        num = lo
    if hi is not None and num > hi:
        num = hi
    return num


def _derive_lain_variants(url: str) -> dict[str, str]:
    """Derive Bangumi large/common/medium/small URLs from one lain.bgm.tv URL."""
    if not url or "lain.bgm.tv" not in url and "lain.bangumi.tv" not in url:
        return {}
    clean = url.replace("http://", "https://", 1)
    if "/pic/cover/" in clean:
        base = re.sub(r"/r/\d+/pic/cover/[lcmsg]/", "/pic/cover/l/", clean)
        base = re.sub(r"/pic/cover/[lcmsg]/", "/pic/cover/l/", base)
        return {
            "large": base,
            "common": base.replace("/pic/cover/l/", "/pic/cover/c/", 1),
            "medium": base.replace("/pic/cover/l/", "/pic/cover/m/", 1),
            "small": base.replace("/pic/cover/l/", "/pic/cover/s/", 1),
        }
    if "/pic/crt/" in clean:
        base = re.sub(r"/r/\d+/pic/crt/[lmsg]/", "/pic/crt/l/", clean)
        base = re.sub(r"/pic/crt/[lmsg]/", "/pic/crt/l/", base)
        return {
            "large": base,
            "common": base.replace("/pic/crt/l/", "/pic/crt/m/", 1),
            "medium": base.replace("/pic/crt/l/", "/pic/crt/m/", 1),
            "small": base.replace("/pic/crt/l/", "/pic/crt/s/", 1),
        }
    return {"large": clean, "common": clean, "medium": clean, "small": clean}


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


_NO_REDIRECT_OPENER = urllib.request.build_opener(_NoRedirectHandler())


def _resolve_single_image(kind: str, item_id: int, timeout: float = 0.9) -> dict[str, str] | None:
    """Follow 302 Location of api.bgm.tv/v0/{kind}/{id}/image?type=large without downloading image bytes."""
    url = f"{API_ORIGIN}/v0/{kind}/{item_id}/image?type=large"
    req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": USER_AGENT})
    try:
        _NO_REDIRECT_OPENER.open(req, timeout=timeout)
        return None
    except urllib.error.HTTPError as err:
        if err.code in (301, 302, 303, 307, 308):
            loc = err.headers.get("Location") or ""
            if loc:
                return _derive_lain_variants(loc)
        if err.code == 404:
            return {"large": "", "common": "", "medium": "", "small": ""}
        return None
    except Exception:
        return None


def _http_fetch_upstream(
    url: str,
    method: str = "GET",
    body: bytes | None = None,
    timeout: float = 1.5,
) -> tuple[int, str, bytes] | None:
    headers = {
        "User-Agent": USER_AGENT,
        "Accept": "application/json",
    }
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=body, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            status = getattr(resp, "status", 200)
            ct = resp.headers.get("Content-Type") or "application/json; charset=utf-8"
            data = resp.read()
            return (status, ct, data)
    except urllib.error.HTTPError as err:
        if err.code == 404:
            return (404, err.headers.get("Content-Type") or "application/json", err.read())
        return None
    except Exception:
        return None


def _parse_expr(expr: str) -> tuple[str, str] | None:
    m = _OP_RE.match(expr.strip())
    if not m:
        return None
    op = m.group(1) or "="
    val = m.group(2).strip()
    if not val:
        return None
    return (op, val)


def _fresh_ttl_seconds(path: str) -> int:
    if path == "/calendar":
        return 3600
    if path.startswith("/p1/trending"):
        return 1800
    if path.startswith("/p1/subjects/"):
        return 3600
    if path.startswith("/v0/episodes"):
        return 1800
    if path.startswith("/v0/persons/") or path.startswith("/v0/characters/"):
        return 86400
    if _SUBJ_SUB_RE.match(path):
        return 86400
    if _SUBJ_RE.match(path):
        return 3600
    return 1800


class ArchiveEngine:
    """Core query, caching, and hybrid live/archive serving engine."""

    def __init__(
        self,
        archive_db: Path,
        cache_db: Path,
        *,
        live_timeout: float = 1.5,
        calendar_timeout: float = 2.0,
        next_timeout: float = 2.5,
        enable_live_upstream: bool = True,
        enable_image_resolve: bool = True,
    ) -> None:
        self.archive_db = Path(archive_db)
        self.cache_db = Path(cache_db)
        self.live_timeout = live_timeout
        self.calendar_timeout = calendar_timeout
        self.next_timeout = next_timeout
        self.enable_live_upstream = enable_live_upstream
        self.enable_image_resolve = enable_image_resolve
        self.started_at = time.time()

        self._tls = threading.local()
        self._bg_lock = threading.Lock()
        self._bg_inflight: set[str] = set()
        self._cb_lock = threading.Lock()
        self._cb_state: dict[str, tuple[int, float]] = {}  # bucket -> (consec_failures, open_until_monotonic)
        self._bg_pool = concurrent.futures.ThreadPoolExecutor(max_workers=6, thread_name_prefix="bgm-bg")
        self._img_pool = concurrent.futures.ThreadPoolExecutor(max_workers=8, thread_name_prefix="bgm-img")
        self._cache_write_lock = threading.Lock()
        self._labels_lock = threading.Lock()
        self._labels_inode: int = -1
        self._labels: dict[str, dict[int, str]] = {"relation": {}, "staff": {}, "char_role": {}}

        self._init_cache_db()

    def close(self) -> None:
        self._bg_pool.shutdown(wait=False)
        self._img_pool.shutdown(wait=False)

    def _init_cache_db(self) -> None:
        self.cache_db.parent.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(str(self.cache_db), timeout=10.0)
        conn.executescript(
            """
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA busy_timeout = 5000;
            PRAGMA cache_size = -16384;

            CREATE TABLE IF NOT EXISTS live_cache (
                cache_key TEXT PRIMARY KEY,
                body TEXT NOT NULL,
                content_type TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            );

            CREATE TABLE IF NOT EXISTS image_cache (
                kind TEXT NOT NULL,
                id INTEGER NOT NULL,
                large TEXT NOT NULL,
                common TEXT NOT NULL,
                medium TEXT NOT NULL,
                small TEXT NOT NULL,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY (kind, id)
            );
            """
        )
        conn.commit()
        conn.close()

    def _get_cache_conn(self) -> sqlite3.Connection:
        conn: sqlite3.Connection | None = getattr(self._tls, "cache_conn", None)
        if conn is None:
            conn = sqlite3.connect(str(self.cache_db), timeout=10.0)
            conn.row_factory = sqlite3.Row
            conn.execute("PRAGMA busy_timeout = 5000")
            self._tls.cache_conn = conn
        return conn

    def _get_archive_conn(self) -> sqlite3.Connection:
        now = time.monotonic()
        conn: sqlite3.Connection | None = getattr(self._tls, "archive_conn", None)
        last_check: float = getattr(self._tls, "archive_checked", 0.0)
        cur_ino: int = getattr(self._tls, "archive_ino", -1)

        if conn is None or (now - last_check) >= 10.0:
            st = os.stat(self.archive_db)
            self._tls.archive_checked = now
            if conn is None or st.st_ino != cur_ino:
                if conn is not None:
                    try:
                        conn.close()
                    except Exception:
                        pass
                uri = f"file:{self.archive_db}?mode=ro"
                conn = sqlite3.connect(uri, uri=True, timeout=10.0)
                conn.row_factory = sqlite3.Row
                conn.execute("PRAGMA query_only = ON")
                conn.execute("PRAGMA cache_size = -32768")
                self._tls.archive_conn = conn
                self._tls.archive_ino = st.st_ino
                self._refresh_labels_if_needed(conn, st.st_ino)
        return conn

    def _refresh_labels_if_needed(self, conn: sqlite3.Connection, inode: int) -> None:
        if inode == self._labels_inode:
            return
        with self._labels_lock:
            if inode == self._labels_inode:
                return
            labels: dict[str, dict[int, str]] = {"relation": {}, "staff": {}, "char_role": {}}
            for row in conn.execute("SELECT kind, id, label FROM label_map"):
                labels.setdefault(row["kind"], {})[int(row["id"])] = str(row["label"])
            self._labels = labels
            self._labels_inode = inode

    def label(self, kind: str, item_id: int, default: str = "") -> str:
        return self._labels.get(kind, {}).get(item_id, default)

    # ------------------------------------------------------------------
    # Persistent live_cache + image_cache helpers
    # ------------------------------------------------------------------
    def _read_live_cache(self, cache_key: str) -> tuple[str, str, int] | None:
        conn = self._get_cache_conn()
        row = conn.execute(
            "SELECT body, content_type, updated_at FROM live_cache WHERE cache_key = ?",
            (cache_key,),
        ).fetchone()
        if not row:
            return None
        return (row["body"], row["content_type"], int(row["updated_at"]))

    def _write_live_cache(self, cache_key: str, body: str, content_type: str) -> None:
        now = int(time.time())
        with self._cache_write_lock:
            conn = self._get_cache_conn()
            conn.execute(
                "INSERT OR REPLACE INTO live_cache(cache_key, body, content_type, updated_at) VALUES (?, ?, ?, ?)",
                (cache_key, body, content_type, now),
            )
            conn.commit()

    def _harvest_images_from_payload(self, path: str, payload: Any) -> None:
        """Harvest any lain.bgm.tv image URLs from live upstream JSON into image_cache."""
        found: dict[tuple[str, int], dict[str, str]] = {}

        def record(kind: str, item_id: Any, raw_images: Any, single_image: Any = None) -> None:
            try:
                iid = int(item_id)
            except (TypeError, ValueError):
                return
            if iid <= 0:
                return
            variants: dict[str, str] = {}
            if isinstance(raw_images, dict):
                for key in ("large", "common", "medium", "small"):
                    val = raw_images.get(key)
                    if isinstance(val, str) and ("lain.bgm.tv" in val or "lain.bangumi.tv" in val):
                        variants[key] = val.replace("http://", "https://", 1)
                if variants and len(variants) < 4:
                    seed = variants.get("large") or variants.get("common") or variants.get("medium") or variants.get("small") or ""
                    derived = _derive_lain_variants(seed)
                    for k, v in derived.items():
                        variants.setdefault(k, v)
            elif isinstance(single_image, str) and ("lain.bgm.tv" in single_image or "lain.bangumi.tv" in single_image):
                variants = _derive_lain_variants(single_image)
            if variants.get("large"):
                found[(kind, iid)] = variants

        def walk(obj: Any, default_kind: str) -> None:
            if isinstance(obj, list):
                for entry in obj:
                    walk(entry, default_kind)
            elif isinstance(obj, dict):
                if "subject" in obj and isinstance(obj["subject"], dict):
                    walk(obj["subject"], "subjects")
                if "actors" in obj and isinstance(obj["actors"], list):
                    walk(obj["actors"], "persons")
                if "items" in obj and isinstance(obj["items"], list):
                    walk(obj["items"], "subjects")
                if "data" in obj and isinstance(obj["data"], list):
                    walk(obj["data"], default_kind)
                if "id" in obj and ("images" in obj or "image" in obj):
                    record(default_kind, obj.get("id"), obj.get("images"), obj.get("image"))

        default_kind = "subjects"
        if path.startswith("/v0/persons/") and not path.endswith("/subjects") and not path.endswith("/characters"):
            default_kind = "persons"
        elif path.startswith("/v0/persons/") and path.endswith("/characters"):
            default_kind = "characters"
        elif path.startswith("/v0/characters/") and path.endswith("/persons"):
            default_kind = "persons"
        elif path.startswith("/v0/characters/") and not path.endswith("/subjects"):
            default_kind = "characters"
        elif path.endswith("/characters"):
            default_kind = "characters"
        elif path.endswith("/persons"):
            default_kind = "persons"

        walk(payload, default_kind)
        if not found:
            return
        now = int(time.time())
        rows = [
            (k, iid, v.get("large", ""), v.get("common", ""), v.get("medium", ""), v.get("small", ""), now)
            for (k, iid), v in found.items()
        ]
        with self._cache_write_lock:
            conn = self._get_cache_conn()
            conn.executemany(
                "INSERT OR REPLACE INTO image_cache(kind, id, large, common, medium, small, updated_at) VALUES (?,?,?,?,?,?,?)",
                rows,
            )
            conn.commit()

    def _get_images_map(
        self,
        kind: str,
        ids: list[int],
        *,
        resolve_missing: bool = True,
        max_resolve: int = 24,
        budget_seconds: float = 1.2,
    ) -> dict[int, dict[str, str]]:
        unique_ids: list[int] = []
        seen: set[int] = set()
        for iid in ids:
            if iid > 0 and iid not in seen:
                seen.add(iid)
                unique_ids.append(iid)
        if not unique_ids:
            return {}

        conn = self._get_cache_conn()
        placeholders = ",".join("?" for _ in unique_ids)
        rows = conn.execute(
            f"SELECT id, large, common, medium, small, updated_at FROM image_cache WHERE kind = ? AND id IN ({placeholders})",
            [kind, *unique_ids],
        ).fetchall()

        now = int(time.time())
        result: dict[int, dict[str, str]] = {}
        cached_ids: set[int] = set()
        for row in rows:
            iid = int(row["id"])
            if row["large"]:
                result[iid] = {
                    "large": row["large"],
                    "common": row["common"],
                    "medium": row["medium"],
                    "small": row["small"],
                }
                cached_ids.add(iid)
            elif now - int(row["updated_at"]) < 7 * 86400:
                # Negative cache for known-missing image (404)
                cached_ids.add(iid)

        if not resolve_missing or not self.enable_image_resolve:
            return result

        missing_all = [iid for iid in unique_ids if iid not in cached_ids]
        missing = missing_all[:max_resolve]
        overflow = missing_all[max_resolve:]
        if not missing:
            return result
        if overflow:
            self._tls.partial_images = True

        futures = {self._img_pool.submit(_resolve_single_image, kind, iid, 1.0): iid for iid in missing}
        done, pending = concurrent.futures.wait(futures.keys(), timeout=budget_seconds)
        if pending:
            self._tls.partial_images = True
        to_save: list[tuple[str, int, str, str, str, str, int]] = []
        for fut in done:
            iid = futures[fut]
            try:
                variants = fut.result()
            except Exception:
                variants = None
            if variants is None:
                continue
            to_save.append(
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
            if variants.get("large"):
                result[iid] = variants

        if to_save:
            with self._cache_write_lock:
                conn = self._get_cache_conn()
                conn.executemany(
                    "INSERT OR REPLACE INTO image_cache(kind, id, large, common, medium, small, updated_at) VALUES (?,?,?,?,?,?,?)",
                    to_save,
                )
                conn.commit()

        # Harvest any slower-finishing 302 futures + overflow IDs asynchronously so next request gets 0ms full covers
        if pending or overflow:
            pending_map = {fut: futures[fut] for fut in pending}
            overflow_ids = list(overflow[:120])

            def _harvest_pending() -> None:
                extra: list[tuple[str, int, str, str, str, str, int]] = []
                if pending_map:
                    done2, _ = concurrent.futures.wait(pending_map.keys(), timeout=3.0)
                    ts = int(time.time())
                    for fut in done2:
                        iid = pending_map[fut]
                        try:
                            v = fut.result()
                        except Exception:
                            v = None
                        if v is not None:
                            extra.append(
                                (kind, iid, v.get("large", ""), v.get("common", ""), v.get("medium", ""), v.get("small", ""), ts)
                            )
                if overflow_ids:
                    ov_futs = {self._img_pool.submit(_resolve_single_image, kind, iid, 1.5): iid for iid in overflow_ids}
                    done3, _ = concurrent.futures.wait(ov_futs.keys(), timeout=12.0)
                    ts = int(time.time())
                    for fut in done3:
                        iid = ov_futs[fut]
                        try:
                            v = fut.result()
                        except Exception:
                            v = None
                        if v is not None:
                            extra.append(
                                (kind, iid, v.get("large", ""), v.get("common", ""), v.get("medium", ""), v.get("small", ""), ts)
                            )
                if extra:
                    with self._cache_write_lock:
                        conn = self._get_cache_conn()
                        conn.executemany(
                            "INSERT OR REPLACE INTO image_cache(kind, id, large, common, medium, small, updated_at) VALUES (?,?,?,?,?,?,?)",
                            extra,
                        )
                        conn.commit()

            self._bg_pool.submit(_harvest_pending)
        return result

    # ------------------------------------------------------------------
    # JSON Formatters matching Bangumi /v0/* exact wire schema
    # ------------------------------------------------------------------
    def _format_subject(self, row: sqlite3.Row, images: dict[str, str] | None, *, include_infobox: bool = True) -> dict[str, Any]:
        tags = json.loads(row["tags_json"]) if row["tags_json"] else []
        meta_tags = json.loads(row["meta_tags_json"]) if row["meta_tags_json"] else []
        rating_count = json.loads(row["rating_count_json"]) if row["rating_count_json"] else {}
        payload: dict[str, Any] = {
            "id": int(row["id"]),
            "type": int(row["type"]),
            "name": row["name"],
            "name_cn": row["name_cn"],
            "summary": row["summary"],
            "nsfw": bool(row["nsfw"]),
            "date": row["date"] or None,
            "platform": row["platform"],
            "eps": int(row["eps"]),
            "total_episodes": int(row["eps"]),
            "images": images if images else None,
            "rating": {
                "rank": int(row["rank"]),
                "total": int(row["rating_total"]),
                "count": rating_count,
                "score": float(row["score"]),
            },
            "collection": {
                "wish": int(row["wish"]),
                "collect": int(row["collect"]),
                "doing": int(row["doing"]),
                "on_hold": int(row["on_hold"]),
                "dropped": int(row["dropped"]),
            },
            "tags": tags,
            "meta_tags": meta_tags,
        }
        if include_infobox:
            payload["infobox"] = json.loads(row["infobox_json"]) if row["infobox_json"] else []
        return payload

    # ------------------------------------------------------------------
    # Archive SQLite + FTS5 Query Handlers
    # ------------------------------------------------------------------
    def query_search_subjects(self, body: dict[str, Any], limit: int, offset: int) -> dict[str, Any]:
        conn = self._get_archive_conn()
        keyword = str(body.get("keyword") or "").strip()
        sort = str(body.get("sort") or "match").strip().lower()
        flt = body.get("filter") if isinstance(body.get("filter"), dict) else {}

        where: list[str] = []
        params: list[Any] = []

        types = flt.get("type")
        if isinstance(types, list) and types:
            valid_types = [int(t) for t in types if isinstance(t, int) or (isinstance(t, str) and t.isdigit())]
            if valid_types:
                where.append(f"s.type IN ({','.join('?' for _ in valid_types)})")
                params.extend(valid_types)
        else:
            where.append("s.type = 2")

        nsfw_val = flt.get("nsfw")
        if nsfw_val is True:
            where.append("s.nsfw = 1")
        else:
            where.append("s.nsfw = 0")

        # Tag filters (AND semantics matching Bangumi v0 search)
        tags = flt.get("tag")
        if isinstance(tags, list):
            for tag in tags:
                tstr = str(tag).strip()
                if tstr:
                    where.append("EXISTS (SELECT 1 FROM subject_tags st WHERE st.subject_id = s.id AND st.tag = ?)")
                    params.append(tstr)

        meta_tags = flt.get("meta_tags")
        if isinstance(meta_tags, list):
            for mtag in meta_tags:
                mstr = str(mtag).strip()
                if mstr:
                    where.append("EXISTS (SELECT 1 FROM subject_meta_tags smt WHERE smt.subject_id = s.id AND smt.tag = ?)")
                    params.append(mstr)

        # Air date filters
        air_dates = flt.get("air_date")
        if isinstance(air_dates, list) and air_dates:
            where.append("s.date != ''")
            for expr in air_dates:
                parsed = _parse_expr(str(expr))
                if parsed:
                    op, val = parsed
                    where.append(f"s.date {op} ?")
                    params.append(val)

        # Rating score filters
        ratings = flt.get("rating")
        if isinstance(ratings, list):
            for expr in ratings:
                parsed = _parse_expr(str(expr))
                if parsed:
                    op, val = parsed
                    try:
                        fval = float(val)
                        where.append(f"s.score {op} ?")
                        params.append(fval)
                    except ValueError:
                        pass

        # Rating count filters
        rating_counts = flt.get("rating_count")
        if isinstance(rating_counts, list):
            for expr in rating_counts:
                parsed = _parse_expr(str(expr))
                if parsed:
                    op, val = parsed
                    try:
                        ival = int(val)
                        where.append(f"s.rating_total {op} ?")
                        params.append(ival)
                    except ValueError:
                        pass

        # Keyword filter: FTS5 trigram for >= 3 chars, LIKE fallback for 1-2 char CJK/short queries
        order_prefix = ""
        order_params: list[Any] = []
        if keyword:
            tokens = [tok for tok in re.split(r"\s+", keyword) if tok]
            use_fts = all(len(tok) >= 3 for tok in tokens) and len(tokens) > 0
            if use_fts:
                fts_expr = " ".join('"' + tok.replace('"', '""') + '"' for tok in tokens)
                where.append("s.id IN (SELECT rowid FROM subjects_fts WHERE subjects_fts MATCH ?)")
                params.append(fts_expr)
            else:
                for tok in tokens:
                    like = f"%{tok}%"
                    where.append("(s.name LIKE ? OR s.name_cn LIKE ? OR s.aliases_text LIKE ? OR s.meta_tags_json LIKE ?)")
                    params.extend([like, like, like, like])
            if sort == "match":
                order_prefix = (
                    "CASE "
                    "WHEN lower(s.name_cn) = lower(?) OR lower(s.name) = lower(?) THEN 0 "
                    "WHEN lower(s.name_cn) LIKE lower(?) OR lower(s.name) LIKE lower(?) THEN 1 "
                    "WHEN s.name_cn LIKE ? OR s.name LIKE ? THEN 2 "
                    "ELSE 3 END ASC, "
                )
                order_params = [keyword, keyword, f"{keyword}%", f"{keyword}%", f"%{keyword}%", f"%{keyword}%"]

        where_sql = " AND ".join(where) if where else "1=1"
        if sort == "rank":
            order_sql = "(CASE WHEN s.rank > 0 THEN 0 ELSE 1 END) ASC, s.rank ASC, s.score DESC, s.rating_total DESC"
        elif sort == "score":
            order_sql = "s.score DESC, s.rating_total DESC, s.heat DESC"
        elif sort == "heat":
            order_sql = "s.heat DESC, s.rating_total DESC, s.id DESC"
        else:
            order_sql = f"{order_prefix}s.heat DESC, s.rating_total DESC, s.id DESC"

        total_row = conn.execute(f"SELECT COUNT(*) AS cnt FROM subjects s WHERE {where_sql}", params).fetchone()
        total = int(total_row["cnt"]) if total_row else 0

        rows = conn.execute(
            f"SELECT s.* FROM subjects s WHERE {where_sql} ORDER BY {order_sql} LIMIT ? OFFSET ?",
            [*params, *order_params, limit, offset],
        ).fetchall()

        ids = [int(r["id"]) for r in rows]
        img_map = self._get_images_map("subjects", ids, resolve_missing=True, max_resolve=min(len(ids), 24))
        data = [self._format_subject(r, img_map.get(int(r["id"])), include_infobox=False) for r in rows]
        return {"total": total, "limit": limit, "offset": offset, "data": data}

    def query_search_persons(self, body: dict[str, Any], limit: int, offset: int) -> dict[str, Any]:
        conn = self._get_archive_conn()
        keyword = str(body.get("keyword") or "").strip()
        flt = body.get("filter") if isinstance(body.get("filter"), dict) else {}
        careers = flt.get("career")

        where: list[str] = []
        params: list[Any] = []
        order_prefix = ""
        order_params: list[Any] = []

        if keyword:
            variants = _keyword_cjk_variants(keyword)
            variant_clauses: list[str] = []
            for variant in variants:
                tokens = [tok for tok in re.split(r"\s+", variant) if tok]
                use_fts = all(len(tok) >= 3 for tok in tokens) and len(tokens) > 0
                if use_fts:
                    fts_expr = " ".join('"' + tok.replace('"', '""') + '"' for tok in tokens)
                    variant_clauses.append("p.id IN (SELECT rowid FROM persons_fts WHERE persons_fts MATCH ?)")
                    params.append(fts_expr)
                else:
                    sub: list[str] = []
                    for tok in tokens:
                        like = f"%{tok}%"
                        sub.append("(p.name LIKE ? OR p.name_cn LIKE ? OR p.aliases_text LIKE ?)")
                        params.extend([like, like, like])
                    if sub:
                        variant_clauses.append("(" + " AND ".join(sub) + ")")
            if variant_clauses:
                where.append("(" + " OR ".join(variant_clauses) + ")")
            exact_parts = []
            prefix_parts = []
            exact_vals: list[Any] = []
            prefix_vals: list[Any] = []
            for variant in variants:
                exact_parts.append("lower(p.name) = lower(?) OR lower(p.name_cn) = lower(?)")
                exact_vals.extend([variant, variant])
                prefix_parts.append("lower(p.name) LIKE lower(?) OR lower(p.name_cn) LIKE lower(?)")
                prefix_vals.extend([f"{variant}%", f"{variant}%"])
            order_prefix = (
                f"CASE WHEN {' OR '.join(exact_parts)} THEN 0 "
                f"WHEN {' OR '.join(prefix_parts)} THEN 1 "
                "ELSE 2 END ASC, "
            )
            order_params = [*exact_vals, *prefix_vals]

        if isinstance(careers, list) and careers:
            clauses = []
            for c in careers:
                cstr = str(c).strip()
                if cstr:
                    clauses.append("p.career_json LIKE ?")
                    params.append(f'%"{cstr}"%')
            if clauses:
                where.append("(" + " OR ".join(clauses) + ")")

        where_sql = " AND ".join(where) if where else "1=1"
        total_row = conn.execute(f"SELECT COUNT(*) AS cnt FROM persons p WHERE {where_sql}", params).fetchone()
        total = int(total_row["cnt"]) if total_row else 0

        rows = conn.execute(
            f"SELECT p.* FROM persons p WHERE {where_sql} ORDER BY {order_prefix}p.collects DESC, p.id ASC LIMIT ? OFFSET ?",
            [*params, *order_params, limit, offset],
        ).fetchall()

        ids = [int(r["id"]) for r in rows]
        img_map = self._get_images_map("persons", ids, resolve_missing=True, max_resolve=min(len(ids), 20))
        data = []
        for r in rows:
            pid = int(r["id"])
            data.append(
                {
                    "id": pid,
                    "name": r["name"],
                    "name_cn": r["name_cn"],
                    "type": int(r["type"]),
                    "career": json.loads(r["career_json"]) if r["career_json"] else [],
                    "short_summary": (r["summary"] or "")[:200],
                    "images": img_map.get(pid),
                    "stat": {"comments": int(r["comments"]), "collects": int(r["collects"])},
                }
            )
        return {"total": total, "limit": limit, "offset": offset, "data": data}

    def _characters_schema_caps(self, conn: sqlite3.Connection) -> tuple[bool, bool]:
        """Detect optional characters_fts and aliases_text columns for smooth rolling DB upgrades."""
        cached_ino = getattr(self._tls, "char_caps_ino", -1)
        cur_ino = getattr(self._tls, "archive_ino", -2)
        if cached_ino == cur_ino:
            return getattr(self._tls, "char_caps", (False, False))
        has_fts = (
            conn.execute(
                "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'characters_fts'"
            ).fetchone()
            is not None
        )
        cols = {str(row["name"]) for row in conn.execute("PRAGMA table_info(characters)")}
        has_aliases = "aliases_text" in cols
        caps = (has_fts, has_aliases)
        self._tls.char_caps = caps
        self._tls.char_caps_ino = cur_ino
        return caps

    def query_search_characters(self, body: dict[str, Any], limit: int, offset: int) -> dict[str, Any]:
        conn = self._get_archive_conn()
        keyword = str(body.get("keyword") or "").strip()
        has_fts, has_aliases = self._characters_schema_caps(conn)

        where: list[str] = []
        params: list[Any] = []
        order_prefix = ""
        order_params: list[Any] = []

        if keyword:
            variants = _keyword_cjk_variants(keyword)
            variant_clauses = []
            for variant in variants:
                tokens = [tok for tok in re.split(r"\s+", variant) if tok]
                use_fts = has_fts and all(len(tok) >= 3 for tok in tokens) and len(tokens) > 0
                if use_fts:
                    fts_expr = " ".join('"' + tok.replace('"', '""') + '"' for tok in tokens)
                    variant_clauses.append("c.id IN (SELECT rowid FROM characters_fts WHERE characters_fts MATCH ?)")
                    params.append(fts_expr)
                else:
                    sub = []
                    for tok in tokens:
                        like = f"%{tok}%"
                        if has_aliases:
                            sub.append("(c.name LIKE ? OR c.name_cn LIKE ? OR c.aliases_text LIKE ?)")
                            params.extend([like, like, like])
                        else:
                            sub.append("(c.name LIKE ? OR c.name_cn LIKE ?)")
                            params.extend([like, like])
                    if sub:
                        variant_clauses.append("(" + " AND ".join(sub) + ")")
            if variant_clauses:
                where.append("(" + " OR ".join(variant_clauses) + ")")
            exact_parts = []
            prefix_parts = []
            exact_vals = []
            prefix_vals = []
            for variant in variants:
                exact_parts.append("lower(c.name_cn) = lower(?) OR lower(c.name) = lower(?)")
                exact_vals.extend([variant, variant])
                prefix_parts.append("lower(c.name_cn) LIKE lower(?) OR lower(c.name) LIKE lower(?)")
                prefix_vals.extend([f"{variant}%", f"{variant}%"])
            order_prefix = (
                f"CASE WHEN {' OR '.join(exact_parts)} THEN 0 "
                f"WHEN {' OR '.join(prefix_parts)} THEN 1 "
                "ELSE 2 END ASC, "
            )
            order_params = [*exact_vals, *prefix_vals]

        where_sql = " AND ".join(where) if where else "1=1"
        total_row = conn.execute(f"SELECT COUNT(*) AS cnt FROM characters c WHERE {where_sql}", params).fetchone()
        total = int(total_row["cnt"]) if total_row else 0

        rows = conn.execute(
            f"SELECT c.* FROM characters c WHERE {where_sql} ORDER BY {order_prefix}c.collects DESC, c.id ASC LIMIT ? OFFSET ?",
            [*params, *order_params, limit, offset],
        ).fetchall()

        ids = [int(r["id"]) for r in rows]
        img_map = self._get_images_map("characters", ids, resolve_missing=True, max_resolve=min(len(ids), 20))
        data = []
        for r in rows:
            cid = int(r["id"])
            data.append(
                {
                    "id": cid,
                    "name": r["name"],
                    "name_cn": r["name_cn"],
                    "type": int(r["role"]),
                    "summary": (r["summary"] or "")[:200],
                    "images": img_map.get(cid),
                    "stat": {"comments": int(r["comments"]), "collects": int(r["collects"])},
                }
            )
        return {"total": total, "limit": limit, "offset": offset, "data": data}

    def query_browse_subjects(self, qs: dict[str, list[str]]) -> dict[str, Any]:
        conn = self._get_archive_conn()
        stype = _safe_int((qs.get("type") or ["2"])[0], 2)
        sort = (qs.get("sort") or ["rank"])[0].strip().lower()
        limit = _safe_int((qs.get("limit") or ["30"])[0], 30, 1, 100)
        offset = _safe_int((qs.get("offset") or ["0"])[0], 0, 0, 100000)
        year = _safe_int((qs.get("year") or ["0"])[0], 0)
        month = _safe_int((qs.get("month") or ["0"])[0], 0)

        where = ["type = ?", "nsfw = 0"]
        params: list[Any] = [stype]
        if year > 0:
            where.append("air_year = ?")
            params.append(year)
        if month > 0:
            where.append("air_month = ?")
            params.append(month)
        if sort == "rank":
            where.append("rank > 0")
            order_sql = "rank ASC, id ASC"
        else:
            where.append("date != ''")
            order_sql = "date DESC, id DESC"

        where_sql = " AND ".join(where)
        total_row = conn.execute(f"SELECT COUNT(*) AS cnt FROM subjects WHERE {where_sql}", params).fetchone()
        total = int(total_row["cnt"]) if total_row else 0
        rows = conn.execute(
            f"SELECT * FROM subjects WHERE {where_sql} ORDER BY {order_sql} LIMIT ? OFFSET ?",
            [*params, limit, offset],
        ).fetchall()
        ids = [int(r["id"]) for r in rows]
        img_map = self._get_images_map("subjects", ids, resolve_missing=True, max_resolve=min(len(ids), 24))
        data = [self._format_subject(r, img_map.get(int(r["id"])), include_infobox=False) for r in rows]
        return {"total": total, "limit": limit, "offset": offset, "data": data}

    def query_subject(self, subject_id: int) -> dict[str, Any] | None:
        conn = self._get_archive_conn()
        row = conn.execute("SELECT * FROM subjects WHERE id = ?", (subject_id,)).fetchone()
        if not row:
            return None
        img_map = self._get_images_map("subjects", [subject_id], resolve_missing=True, max_resolve=1, budget_seconds=1.5)
        return self._format_subject(row, img_map.get(subject_id), include_infobox=True)

    def query_subject_relations(self, subject_id: int) -> list[dict[str, Any]]:
        conn = self._get_archive_conn()
        rows = conn.execute(
            """
            SELECT sr.related_subject_id, sr.relation_type, s.type, s.name, s.name_cn
            FROM subject_relations sr
            JOIN subjects s ON s.id = sr.related_subject_id
            WHERE sr.subject_id = ?
            ORDER BY sr.sort_order ASC, sr.related_subject_id ASC
            """,
            (subject_id,),
        ).fetchall()
        ids = [int(r["related_subject_id"]) for r in rows]
        img_map = self._get_images_map("subjects", ids, resolve_missing=True, max_resolve=min(len(ids), 16))
        result = []
        for r in rows:
            rid = int(r["related_subject_id"])
            result.append(
                {
                    "id": rid,
                    "type": int(r["type"]),
                    "relation": self.label("relation", int(r["relation_type"]), "关联"),
                    "name": r["name"],
                    "name_cn": r["name_cn"],
                    "images": img_map.get(rid),
                }
            )
        return result

    def query_subject_characters(self, subject_id: int) -> list[dict[str, Any]]:
        conn = self._get_archive_conn()
        rows = conn.execute(
            """
            SELECT sc.character_id, sc.role_type, c.name, c.role
            FROM subject_characters sc
            JOIN characters c ON c.id = sc.character_id
            WHERE sc.subject_id = ?
            ORDER BY sc.role_type ASC, sc.sort_order ASC, sc.character_id ASC
            """,
            (subject_id,),
        ).fetchall()
        actor_rows = conn.execute(
            """
            SELECT pc.character_id, p.id AS person_id, p.name AS person_name, p.type AS person_type
            FROM person_characters pc
            JOIN persons p ON p.id = pc.person_id
            WHERE pc.subject_id = ?
            """,
            (subject_id,),
        ).fetchall()
        actors_by_char: dict[int, list[dict[str, Any]]] = {}
        for ar in actor_rows:
            cid = int(ar["character_id"])
            actors_by_char.setdefault(cid, []).append(
                {"id": int(ar["person_id"]), "name": ar["person_name"], "type": int(ar["person_type"])}
            )

        char_ids = [int(r["character_id"]) for r in rows]
        img_map = self._get_images_map("characters", char_ids, resolve_missing=True, max_resolve=min(len(char_ids), 16))
        result = []
        for r in rows:
            cid = int(r["character_id"])
            result.append(
                {
                    "id": cid,
                    "name": r["name"],
                    "type": int(r["role"]),
                    "relation": self.label("char_role", int(r["role_type"]), "配角"),
                    "images": img_map.get(cid),
                    "actors": actors_by_char.get(cid, []),
                }
            )
        return result

    def query_subject_persons(self, subject_id: int) -> list[dict[str, Any]]:
        conn = self._get_archive_conn()
        rows = conn.execute(
            """
            SELECT sp.person_id, sp.position, p.name, p.type, p.career_json
            FROM subject_persons sp
            JOIN persons p ON p.id = sp.person_id
            WHERE sp.subject_id = ?
            ORDER BY sp.position ASC, sp.person_id ASC
            """,
            (subject_id,),
        ).fetchall()
        person_ids = [int(r["person_id"]) for r in rows]
        img_map = self._get_images_map("persons", person_ids, resolve_missing=True, max_resolve=min(len(person_ids), 16))
        result = []
        for r in rows:
            pid = int(r["person_id"])
            result.append(
                {
                    "id": pid,
                    "name": r["name"],
                    "type": int(r["type"]),
                    "relation": self.label("staff", int(r["position"]), "制作人员"),
                    "career": json.loads(r["career_json"]) if r["career_json"] else [],
                    "images": img_map.get(pid),
                }
            )
        return result

    def query_episodes(self, qs: dict[str, list[str]]) -> dict[str, Any]:
        conn = self._get_archive_conn()
        subject_id = _safe_int((qs.get("subject_id") or ["0"])[0], 0)
        ep_type_raw = (qs.get("type") or [""])[0].strip()
        limit = _safe_int((qs.get("limit") or ["100"])[0], 100, 1, 200)
        offset = _safe_int((qs.get("offset") or ["0"])[0], 0, 0, 100000)

        where = ["subject_id = ?"]
        params: list[Any] = [subject_id]
        if ep_type_raw != "" and ep_type_raw.isdigit():
            where.append("type = ?")
            params.append(int(ep_type_raw))
        where_sql = " AND ".join(where)
        total_row = conn.execute(f"SELECT COUNT(*) AS cnt FROM episodes WHERE {where_sql}", params).fetchone()
        total = int(total_row["cnt"]) if total_row else 0
        rows = conn.execute(
            f"SELECT * FROM episodes WHERE {where_sql} ORDER BY type ASC, sort ASC, id ASC LIMIT ? OFFSET ?",
            [*params, limit, offset],
        ).fetchall()
        data = [
            {
                "id": int(r["id"]),
                "type": int(r["type"]),
                "name": r["name"],
                "name_cn": r["name_cn"],
                "sort": float(r["sort"]),
                "ep": float(r["ep"]) if r["ep"] is not None else float(r["sort"]),
                "airdate": r["airdate"],
                "comment": 0,
                "duration": r["duration"],
                "desc": r["desc"],
                "disc": int(r["disc"]),
            }
            for r in rows
        ]
        return {"total": total, "limit": limit, "offset": offset, "data": data}

    def query_person(self, person_id: int) -> dict[str, Any] | None:
        conn = self._get_archive_conn()
        row = conn.execute("SELECT * FROM persons WHERE id = ?", (person_id,)).fetchone()
        if not row:
            return None
        img_map = self._get_images_map("persons", [person_id], resolve_missing=True, max_resolve=1, budget_seconds=1.5)
        return {
            "id": int(row["id"]),
            "name": row["name"],
            "type": int(row["type"]),
            "career": json.loads(row["career_json"]) if row["career_json"] else [],
            "summary": row["summary"],
            "images": img_map.get(person_id),
            "infobox": json.loads(row["infobox_json"]) if row["infobox_json"] else [],
            "stat": {"comments": int(row["comments"]), "collects": int(row["collects"])},
        }

    def query_person_subjects(self, person_id: int) -> list[dict[str, Any]]:
        conn = self._get_archive_conn()
        rows = conn.execute(
            """
            SELECT sp.subject_id, sp.position, s.type, s.name, s.name_cn
            FROM subject_persons sp
            JOIN subjects s ON s.id = sp.subject_id
            WHERE sp.person_id = ?
            ORDER BY s.date DESC, sp.subject_id DESC
            """,
            (person_id,),
        ).fetchall()
        sids = [int(r["subject_id"]) for r in rows]
        img_map = self._get_images_map("subjects", sids, resolve_missing=True, max_resolve=min(len(sids), 48), budget_seconds=1.4)
        result = []
        for r in rows:
            sid = int(r["subject_id"])
            img = img_map.get(sid)
            result.append(
                {
                    "id": sid,
                    "type": int(r["type"]),
                    "name": r["name"],
                    "name_cn": r["name_cn"],
                    "image": (img.get("large") or img.get("common") or img.get("medium")) if img else None,
                    "staff": self.label("staff", int(r["position"]), "制作人员"),
                }
            )
        return result

    def query_person_characters(self, person_id: int) -> list[dict[str, Any]]:
        conn = self._get_archive_conn()
        rows = conn.execute(
            """
            SELECT pc.character_id, pc.subject_id, c.name AS char_name,
                   s.type AS subject_type, s.name AS subject_name, s.name_cn AS subject_name_cn,
                   sc.role_type AS role_type
            FROM person_characters pc
            JOIN characters c ON c.id = pc.character_id
            JOIN subjects s ON s.id = pc.subject_id
            LEFT JOIN subject_characters sc
              ON sc.subject_id = pc.subject_id AND sc.character_id = pc.character_id
            WHERE pc.person_id = ?
            ORDER BY s.date DESC, pc.subject_id DESC
            """,
            (person_id,),
        ).fetchall()
        result = []
        for r in rows:
            role_type = int(r["role_type"]) if r["role_type"] is not None else 0
            result.append(
                {
                    "id": int(r["character_id"]),
                    "name": r["char_name"],
                    "subject_id": int(r["subject_id"]),
                    "subject_type": int(r["subject_type"]),
                    "subject_name": r["subject_name"],
                    "subject_name_cn": r["subject_name_cn"],
                    "staff": self.label("char_role", role_type, "") if role_type else None,
                }
            )
        return result

    def query_character(self, character_id: int) -> dict[str, Any] | None:
        conn = self._get_archive_conn()
        row = conn.execute("SELECT * FROM characters WHERE id = ?", (character_id,)).fetchone()
        if not row:
            return None
        img_map = self._get_images_map("characters", [character_id], resolve_missing=True, max_resolve=1, budget_seconds=1.5)
        return {
            "id": int(row["id"]),
            "name": row["name"],
            "type": int(row["role"]),
            "summary": row["summary"],
            "images": img_map.get(character_id),
            "infobox": json.loads(row["infobox_json"]) if row["infobox_json"] else [],
            "stat": {"comments": int(row["comments"]), "collects": int(row["collects"])},
        }

    def query_character_subjects(self, character_id: int) -> list[dict[str, Any]]:
        conn = self._get_archive_conn()
        rows = conn.execute(
            """
            SELECT sc.subject_id, sc.role_type, s.type, s.name, s.name_cn
            FROM subject_characters sc
            JOIN subjects s ON s.id = sc.subject_id
            WHERE sc.character_id = ?
            ORDER BY s.date DESC, sc.subject_id DESC
            """,
            (character_id,),
        ).fetchall()
        sids = [int(r["subject_id"]) for r in rows]
        img_map = self._get_images_map("subjects", sids, resolve_missing=True, max_resolve=min(len(sids), 20))
        result = []
        for r in rows:
            sid = int(r["subject_id"])
            img = img_map.get(sid)
            result.append(
                {
                    "id": sid,
                    "type": int(r["type"]),
                    "name": r["name"],
                    "name_cn": r["name_cn"],
                    "image": (img.get("large") or img.get("common") or img.get("medium")) if img else None,
                    "staff": self.label("char_role", int(r["role_type"]), "配角"),
                }
            )
        return result

    def query_character_persons(self, character_id: int) -> list[dict[str, Any]]:
        conn = self._get_archive_conn()
        rows = conn.execute(
            """
            SELECT pc.person_id, pc.subject_id, p.name AS person_name, p.type AS person_type,
                   s.type AS subject_type, s.name AS subject_name, s.name_cn AS subject_name_cn,
                   sc.role_type AS role_type
            FROM person_characters pc
            JOIN persons p ON p.id = pc.person_id
            JOIN subjects s ON s.id = pc.subject_id
            LEFT JOIN subject_characters sc
              ON sc.subject_id = pc.subject_id AND sc.character_id = pc.character_id
            WHERE pc.character_id = ?
            ORDER BY s.date DESC, pc.subject_id DESC
            """,
            (character_id,),
        ).fetchall()
        pids = [int(r["person_id"]) for r in rows]
        img_map = self._get_images_map("persons", pids, resolve_missing=True, max_resolve=min(len(pids), 16))
        result = []
        for r in rows:
            pid = int(r["person_id"])
            role_type = int(r["role_type"]) if r["role_type"] is not None else 0
            result.append(
                {
                    "id": pid,
                    "name": r["person_name"],
                    "type": int(r["person_type"]),
                    "images": img_map.get(pid),
                    "subject_id": int(r["subject_id"]),
                    "subject_name": r["subject_name"],
                    "subject_name_cn": r["subject_name_cn"],
                    "subject_type": int(r["subject_type"]),
                    "staff": self.label("char_role", role_type, "") if role_type else None,
                }
            )
        return result

    def query_calendar_fallback(self) -> list[dict[str, Any]]:
        conn = self._get_archive_conn()
        rows = conn.execute(
            """
            SELECT b.weekday, s.*
            FROM bgmlist_airing b
            JOIN subjects s ON s.id = b.subject_id
            WHERE s.type = 2 AND s.nsfw = 0
            ORDER BY b.weekday ASC, s.doing DESC, s.heat DESC
            """
        ).fetchall()
        sids = [int(r["id"]) for r in rows]
        img_map = self._get_images_map("subjects", sids, resolve_missing=True, max_resolve=min(len(sids), 36), budget_seconds=0.55)
        by_day: dict[int, list[dict[str, Any]]] = {d: [] for d in range(1, 8)}
        for r in rows:
            wd = int(r["weekday"])
            if wd in by_day:
                by_day[wd].append(self._format_subject(r, img_map.get(int(r["id"])), include_infobox=False))
        return [{"weekday": WEEKDAY_META[d], "items": by_day[d]} for d in range(1, 8)]

    def query_trending_fallback(self, limit: int, offset: int) -> dict[str, Any]:
        conn = self._get_archive_conn()
        cutoff = (dt.date.today() - dt.timedelta(days=240)).isoformat()
        rows = conn.execute(
            """
            SELECT * FROM subjects
            WHERE type = 2 AND nsfw = 0 AND date >= ?
            ORDER BY doing DESC, heat DESC, score DESC
            LIMIT ? OFFSET ?
            """,
            (cutoff, limit, offset),
        ).fetchall()
        sids = [int(r["id"]) for r in rows]
        img_map = self._get_images_map("subjects", sids, resolve_missing=True, max_resolve=min(len(sids), 20))
        data = []
        for r in rows:
            sid = int(r["id"])
            data.append(
                {
                    "subject": {
                        "id": sid,
                        "type": int(r["type"]),
                        "nsfw": bool(r["nsfw"]),
                        "name": r["name"],
                        "nameCN": r["name_cn"],
                        "images": img_map.get(sid),
                    },
                    "count": int(r["doing"]),
                }
            )
        return {"total": len(data), "data": data}

    # ------------------------------------------------------------------
    # Unified Hybrid Request Dispatch
    # ------------------------------------------------------------------
    def _cb_bucket(self, path: str) -> str:
        if path == "/calendar":
            return "calendar"
        if path.startswith("/v0/episodes"):
            return "episodes"
        if path.startswith("/p1/"):
            return "next"
        if path.startswith("/v0/persons/") or path.startswith("/v0/characters/"):
            return "people"
        return "subjects"

    def _is_cb_open(self, bucket: str) -> bool:
        with self._cb_lock:
            failures, open_until = self._cb_state.get(bucket, (0, 0.0))
            return time.monotonic() < open_until

    def _record_cb_result(self, bucket: str, ok: bool) -> None:
        with self._cb_lock:
            if ok:
                self._cb_state[bucket] = (0, 0.0)
                return
            failures, _ = self._cb_state.get(bucket, (0, 0.0))
            failures += 1
            threshold = 1 if bucket == "calendar" else 2
            open_until = time.monotonic() + 120.0 if failures >= threshold else 0.0
            self._cb_state[bucket] = (failures, open_until)

    def _schedule_bg_refresh(self, cache_key: str, upstream_url: str, path: str, timeout: float) -> None:
        if not self.enable_live_upstream:
            return
        with self._bg_lock:
            if cache_key in self._bg_inflight:
                return
            self._bg_inflight.add(cache_key)

        bucket = self._cb_bucket(path)

        def task() -> None:
            try:
                res = _http_fetch_upstream(upstream_url, method="GET", timeout=timeout)
                if res and res[0] == 200 and "json" in res[1].lower():
                    text = res[2].decode("utf-8")
                    parsed = json.loads(text)
                    self._write_live_cache(cache_key, text, res[1])
                    self._harvest_images_from_payload(path, parsed)
                    self._record_cb_result(bucket, True)
            except Exception:
                pass
            finally:
                with self._bg_lock:
                    self._bg_inflight.discard(cache_key)

        self._bg_pool.submit(task)

    def _is_recent_subject(self, subject_id: int) -> bool:
        """Return True for currently airing or recently aired (<180d) anime that benefit from live checks."""
        conn = self._get_archive_conn()
        airing = conn.execute("SELECT 1 FROM bgmlist_airing WHERE subject_id = ?", (subject_id,)).fetchone()
        if airing:
            return True
        row = conn.execute("SELECT date FROM subjects WHERE id = ?", (subject_id,)).fetchone()
        if not row:
            return True  # Not in archive yet -> must ask live upstream
        dstr = str(row["date"] or "").strip()
        if not dstr:
            return True  # Undated / upcoming TBA anime -> check live
        cutoff = (dt.date.today() - dt.timedelta(days=180)).isoformat()
        return dstr >= cutoff

    def _serve_archive_first(
        self,
        *,
        cache_key: str,
        upstream_url: str,
        path: str,
        fallback_fn: Any,
        bypass_cache: bool = False,
    ) -> tuple[int, str, bytes, str]:
        """Serve from live_cache if present, otherwise immediately from local Archive (<15ms)
        while refreshing live_cache silently in the background."""
        ttl = _fresh_ttl_seconds(path)
        cached = self._read_live_cache(cache_key)
        now = int(time.time())

        if cached and not bypass_cache:
            body, ct, updated_at = cached
            if (now - updated_at) < ttl:
                return (200, ct, body.encode("utf-8"), "live-cache")
            self._schedule_bg_refresh(cache_key, upstream_url, path, 4.0)
            return (200, ct, body.encode("utf-8"), "live-cache-stale")

        if bypass_cache and self.enable_live_upstream:
            return self._serve_hybrid_get(
                cache_key=cache_key,
                upstream_url=upstream_url,
                path=path,
                timeout=self.live_timeout,
                fallback_fn=fallback_fn,
                bypass_cache=True,
            )

        result = fallback_fn()
        if result is not None:
            # Schedule silent background live refresh if upstream circuit for this bucket is closed
            if self.enable_live_upstream and not self._is_cb_open(self._cb_bucket(path)):
                self._schedule_bg_refresh(cache_key, upstream_url, path, 4.0)
            raw = json.dumps(result, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
            return (200, "application/json; charset=utf-8", raw, "archive")

        # Not present in Archive (e.g., brand-new entry created after Wednesday dump): try live!
        return self._serve_hybrid_get(
            cache_key=cache_key,
            upstream_url=upstream_url,
            path=path,
            timeout=self.live_timeout,
            fallback_fn=None,
            bypass_cache=bypass_cache,
        )

    def _serve_hybrid_get(
        self,
        *,
        cache_key: str,
        upstream_url: str,
        path: str,
        timeout: float,
        fallback_fn: Any | None,
        bypass_cache: bool = False,
    ) -> tuple[int, str, bytes, str]:
        ttl = _fresh_ttl_seconds(path)
        cached = self._read_live_cache(cache_key)
        now = int(time.time())

        if cached and not bypass_cache:
            body, ct, updated_at = cached
            if (now - updated_at) < ttl:
                return (200, ct, body.encode("utf-8"), "live-cache")
            # Stale HIT: return immediately and refresh in background!
            self._schedule_bg_refresh(cache_key, upstream_url, path, max(timeout, 4.0))
            return (200, ct, body.encode("utf-8"), "live-cache-stale")

        bucket = self._cb_bucket(path)
        cb_open = fallback_fn is not None and not bypass_cache and self._is_cb_open(bucket)
        if self.enable_live_upstream and not cb_open:
            res = _http_fetch_upstream(upstream_url, method="GET", timeout=timeout)
            if res is not None:
                status, ct, data = res
                if status == 200 and "json" in ct.lower():
                    try:
                        text = data.decode("utf-8")
                        parsed = json.loads(text)
                        self._write_live_cache(cache_key, text, ct)
                        self._harvest_images_from_payload(path, parsed)
                        self._record_cb_result(bucket, True)
                        return (200, ct, data, "live")
                    except Exception:
                        pass
                elif status == 404 and fallback_fn is None:
                    return (404, ct, data, "live-404")
            self._record_cb_result(bucket, False)
        elif self.enable_live_upstream and cb_open:
            # Serve Archive instantly while letting background probe detect recovery
            self._schedule_bg_refresh(cache_key, upstream_url, path, max(timeout, 3.0))

        # Live upstream failed/timed out (or circuit-open): serve stale cache if available, else local Archive!
        if cached:
            body, ct, _ = cached
            return (200, ct, body.encode("utf-8"), "live-cache-fallback")

        if fallback_fn is not None:
            result = fallback_fn()
            if result is None:
                return (404, "application/json; charset=utf-8", b'{"title":"Not Found"}', "archive-404")
            raw = json.dumps(result, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
            return (200, "application/json; charset=utf-8", raw, "archive-fallback")

        return (502, "application/json; charset=utf-8", b'{"title":"Bad Gateway"}', "upstream-error")

    def health(self) -> dict[str, Any]:
        aconn = self._get_archive_conn()
        cconn = self._get_cache_conn()
        meta = {r["key"]: r["value"] for r in aconn.execute("SELECT key, value FROM meta")}
        live_rows = int(cconn.execute("SELECT COUNT(*) FROM live_cache").fetchone()[0])
        img_rows = int(cconn.execute("SELECT COUNT(*) FROM image_cache WHERE large != ''").fetchone()[0])
        return {
            "ok": True,
            "uptime_seconds": round(time.time() - self.started_at, 1),
            "archive_version": meta.get("archive_version", ""),
            "archive_built_at": meta.get("built_at", ""),
            "archive_stats": json.loads(meta["stats_json"]) if "stats_json" in meta else {},
            "archive_db_mb": round(self.archive_db.stat().st_size / (1024 * 1024), 1),
            "cache_db_mb": round(self.cache_db.stat().st_size / (1024 * 1024), 1),
            "live_cache_entries": live_rows,
            "image_cache_entries": img_rows,
        }

    def handle_request(
        self,
        method: str,
        raw_path: str,
        body_bytes: bytes = b"",
        *,
        bypass_cache: bool = False,
    ) -> tuple[int, str, bytes, str]:
        self._tls.partial_images = False
        parsed = urllib.parse.urlsplit(raw_path)
        path = parsed.path
        if path.startswith("/bgm-origin/"):
            path = path[len("/bgm-origin"):]
        elif path == "/bgm-origin":
            path = "/"

        # Target next.bgm.tv when prefixed with /next/
        is_next = False
        if path.startswith("/next/"):
            is_next = True
            path = path[len("/next"):]

        if path == "/_health":
            data = json.dumps(self.health(), ensure_ascii=False).encode("utf-8")
            return (200, "application/json; charset=utf-8", data, "health")

        # Hard refusal of any user/auth/session route (defense in depth)
        if _PRIVATE_RE.match(path):
            return (403, "application/json; charset=utf-8", b'{"title":"Forbidden"}', "forbidden")

        qs = urllib.parse.parse_qs(parsed.query, keep_blank_values=False)
        query_suffix = f"?{parsed.query}" if parsed.query else ""

        # 1. Archive-FIRST: POST /v0/search/subjects, /v0/search/persons & /v0/search/characters
        if method == "POST" and path in ("/v0/search/subjects", "/v0/search/persons", "/v0/search/characters"):
            try:
                body_obj = json.loads(body_bytes.decode("utf-8")) if body_bytes else {}
                if not isinstance(body_obj, dict):
                    body_obj = {}
            except Exception:
                return (400, "application/json; charset=utf-8", b'{"title":"Invalid JSON"}', "bad-request")
            limit = _safe_int((qs.get("limit") or ["24"])[0], 24, 1, 100)
            offset = _safe_int((qs.get("offset") or ["0"])[0], 0, 0, 100000)
            if path == "/v0/search/subjects":
                result = self.query_search_subjects(body_obj, limit, offset)
            elif path == "/v0/search/persons":
                result = self.query_search_persons(body_obj, limit, offset)
            else:
                result = self.query_search_characters(body_obj, limit, offset)
            raw = json.dumps(result, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
            return (200, "application/json; charset=utf-8", raw, "archive")

        if method != "GET":
            return (405, "application/json; charset=utf-8", b'{"title":"Method Not Allowed"}', "method-not-allowed")

        # 2. Archive-FIRST: GET /v0/subjects?... (directory browse)
        if path in ("/v0/subjects", "/v0/subjects/"):
            result = self.query_browse_subjects(qs)
            raw = json.dumps(result, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
            return (200, "application/json; charset=utf-8", raw, "archive")

        # 3. next.bgm.tv (/p1/*)
        if is_next or path.startswith("/p1/"):
            upstream_url = f"{NEXT_ORIGIN}{path}{query_suffix}"
            cache_key = f"next:{path}{query_suffix}"
            fallback = None
            if path.startswith("/p1/trending/subjects"):
                limit = _safe_int((qs.get("limit") or ["20"])[0], 20, 1, 50)
                offset = _safe_int((qs.get("offset") or ["0"])[0], 0, 0, 1000)
                fallback = lambda: self.query_trending_fallback(limit, offset)
            return self._serve_hybrid_get(
                cache_key=cache_key,
                upstream_url=upstream_url,
                path=path,
                timeout=self.next_timeout,
                fallback_fn=fallback,
                bypass_cache=bypass_cache,
            )

        # 4. GET /calendar
        if path in ("/calendar", "/calendar/"):
            return self._serve_hybrid_get(
                cache_key="api:/calendar",
                upstream_url=f"{API_ORIGIN}/calendar",
                path="/calendar",
                timeout=self.calendar_timeout,
                fallback_fn=self.query_calendar_fallback,
                bypass_cache=bypass_cache,
            )

        # 5. GET /v0/episodes?... (Archive-first for completed older anime; fast live for airing/recent)
        if path in ("/v0/episodes", "/v0/episodes/"):
            sid = _safe_int((qs.get("subject_id") or ["0"])[0], 0)
            if sid > 0 and not self._is_recent_subject(sid):
                return self._serve_archive_first(
                    cache_key=f"api:{path}{query_suffix}",
                    upstream_url=f"{API_ORIGIN}{path}{query_suffix}",
                    path="/v0/episodes",
                    fallback_fn=lambda: self.query_episodes(qs),
                    bypass_cache=bypass_cache,
                )
            return self._serve_hybrid_get(
                cache_key=f"api:{path}{query_suffix}",
                upstream_url=f"{API_ORIGIN}{path}{query_suffix}",
                path="/v0/episodes",
                timeout=min(self.live_timeout, 1.0),
                fallback_fn=lambda: self.query_episodes(qs),
                bypass_cache=bypass_cache,
            )

        # 6. GET /v0/subjects/{id} & sub-resources
        m = _SUBJ_RE.match(path)
        if m:
            sid = int(m.group(1))
            if not self._is_recent_subject(sid):
                return self._serve_archive_first(
                    cache_key=f"api:/v0/subjects/{sid}",
                    upstream_url=f"{API_ORIGIN}/v0/subjects/{sid}",
                    path=f"/v0/subjects/{sid}",
                    fallback_fn=lambda: self.query_subject(sid),
                    bypass_cache=bypass_cache,
                )
            return self._serve_hybrid_get(
                cache_key=f"api:/v0/subjects/{sid}",
                upstream_url=f"{API_ORIGIN}/v0/subjects/{sid}",
                path=f"/v0/subjects/{sid}",
                timeout=min(self.live_timeout, 1.0),
                fallback_fn=lambda: self.query_subject(sid),
                bypass_cache=bypass_cache,
            )
        m = _SUBJ_SUB_RE.match(path)
        if m:
            sid = int(m.group(1))
            sub = m.group(2)
            fb_map = {
                "subjects": lambda: self.query_subject_relations(sid),
                "characters": lambda: self.query_subject_characters(sid),
                "persons": lambda: self.query_subject_persons(sid),
            }
            # /characters and /persons return all 30-100 cast/staff avatars in one ~280ms
            # upstream call from Tokyo; prefer fast live try (1.2s) over Archive-first so
            # every avatar loads completely on the very first open, with instant Archive fallback.
            if sub == "subjects" and not self._is_recent_subject(sid):
                return self._serve_archive_first(
                    cache_key=f"api:/v0/subjects/{sid}/{sub}",
                    upstream_url=f"{API_ORIGIN}/v0/subjects/{sid}/{sub}",
                    path=f"/v0/subjects/{sid}/{sub}",
                    fallback_fn=fb_map[sub],
                    bypass_cache=bypass_cache,
                )
            return self._serve_hybrid_get(
                cache_key=f"api:/v0/subjects/{sid}/{sub}",
                upstream_url=f"{API_ORIGIN}/v0/subjects/{sid}/{sub}",
                path=f"/v0/subjects/{sid}/{sub}",
                timeout=min(self.live_timeout, 1.2),
                fallback_fn=fb_map[sub],
                bypass_cache=bypass_cache,
            )

        # 7. GET /v0/persons/{id} & sub-resources (Archive-first + background SWR for instant studio/creator loads)
        m = _PERSON_RE.match(path)
        if m:
            pid = int(m.group(1))
            return self._serve_archive_first(
                cache_key=f"api:/v0/persons/{pid}",
                upstream_url=f"{API_ORIGIN}/v0/persons/{pid}",
                path=f"/v0/persons/{pid}",
                fallback_fn=lambda: self.query_person(pid),
                bypass_cache=bypass_cache,
            )
        m = _PERSON_SUB_RE.match(path)
        if m:
            pid = int(m.group(1))
            sub = m.group(2)
            fb_map = {
                "subjects": lambda: self.query_person_subjects(pid),
                "characters": lambda: self.query_person_characters(pid),
            }
            return self._serve_archive_first(
                cache_key=f"api:/v0/persons/{pid}/{sub}",
                upstream_url=f"{API_ORIGIN}/v0/persons/{pid}/{sub}",
                path=f"/v0/persons/{pid}/{sub}",
                fallback_fn=fb_map[sub],
                bypass_cache=bypass_cache,
            )

        # 8. GET /v0/characters/{id} & sub-resources (Archive-first + background SWR)
        m = _CHAR_RE.match(path)
        if m:
            cid = int(m.group(1))
            return self._serve_archive_first(
                cache_key=f"api:/v0/characters/{cid}",
                upstream_url=f"{API_ORIGIN}/v0/characters/{cid}",
                path=f"/v0/characters/{cid}",
                fallback_fn=lambda: self.query_character(cid),
                bypass_cache=bypass_cache,
            )
        m = _CHAR_SUB_RE.match(path)
        if m:
            cid = int(m.group(1))
            sub = m.group(2)
            fb_map = {
                "subjects": lambda: self.query_character_subjects(cid),
                "persons": lambda: self.query_character_persons(cid),
            }
            return self._serve_archive_first(
                cache_key=f"api:/v0/characters/{cid}/{sub}",
                upstream_url=f"{API_ORIGIN}/v0/characters/{cid}/{sub}",
                path=f"/v0/characters/{cid}/{sub}",
                fallback_fn=fb_map[sub],
                bypass_cache=bypass_cache,
            )

        # 9. Generic public API pass-through with persistent live_cache
        if path.startswith("/v0/"):
            return self._serve_hybrid_get(
                cache_key=f"api:{path}{query_suffix}",
                upstream_url=f"{API_ORIGIN}{path}{query_suffix}",
                path=path,
                timeout=self.live_timeout,
                fallback_fn=None,
                bypass_cache=bypass_cache,
            )

        return (404, "application/json; charset=utf-8", b'{"title":"Not Found"}', "not-found")


class BangumiArchiveHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, server_address: tuple[str, int], engine: ArchiveEngine, origin_key: str) -> None:
        self.engine = engine
        self.origin_key = origin_key
        super().__init__(server_address, BangumiArchiveHandler)


class BangumiArchiveHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format: str, *args: Any) -> None:
        # Compact single-line request logging without secrets
        sys.stderr.write(f"[bgm-archive] {self.address_string()} {format % args}\n")

    def _authorized(self) -> bool:
        expected = self.server.origin_key  # type: ignore[attr-defined]
        if not expected:
            return True
        provided = self.headers.get("X-Doki-Origin-Key") or ""
        return hmac.compare_digest(provided, expected)

    def _send(self, status: int, content_type: str, body: bytes, source: str = "", partial_images: bool = False) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        if source:
            self.send_header("X-Doki-Origin-Source", source)
        if partial_images:
            self.send_header("X-Doki-Partial-Images", "1")
        self.end_headers()
        self.wfile.write(body)

    def _dispatch(self, method: str) -> None:
        if not self._authorized():
            self._send(404, "text/plain; charset=utf-8", b"Not Found")
            return
        body = b""
        if method == "POST":
            length = _safe_int(self.headers.get("Content-Length"), 0, 0, 1024 * 64)
            if length > 0:
                body = self.rfile.read(length)
        bypass = self.headers.get("X-Doki-No-Cache") == "1"
        try:
            engine = self.server.engine  # type: ignore[attr-defined]
            status, ct, data, source = engine.handle_request(
                method, self.path, body, bypass_cache=bypass
            )
            partial = bool(getattr(engine._tls, "partial_images", False))
            self._send(status, ct, data, source, partial_images=partial)
        except Exception as err:
            err_body = json.dumps({"title": "Internal Error", "detail": type(err).__name__}).encode("utf-8")
            self._send(500, "application/json; charset=utf-8", err_body, "error")

    def do_GET(self) -> None:
        self._dispatch("GET")

    def do_POST(self) -> None:
        self._dispatch("POST")


def main() -> int:
    parser = argparse.ArgumentParser(description="Run Doki Bangumi Archive SQLite/FTS5 origin server.")
    parser.add_argument("--host", default=os.environ.get("DOKI_BGM_HOST", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=int(os.environ.get("DOKI_BGM_PORT", "8791")))
    parser.add_argument("--archive-db", type=Path, default=Path(os.environ.get("DOKI_BGM_ARCHIVE_DB", "/var/lib/doki-bgm-archive/archive.db")))
    parser.add_argument("--cache-db", type=Path, default=Path(os.environ.get("DOKI_BGM_CACHE_DB", "/var/lib/doki-bgm-archive/cache.db")))
    parser.add_argument("--live-timeout", type=float, default=float(os.environ.get("DOKI_BGM_LIVE_TIMEOUT", "1.5")))
    args = parser.parse_args()

    origin_key = os.environ.get("DOKI_ORIGIN_KEY", "").strip()
    engine = ArchiveEngine(
        args.archive_db,
        args.cache_db,
        live_timeout=args.live_timeout,
    )
    server = BangumiArchiveHTTPServer((args.host, args.port), engine, origin_key)

    def _shutdown(signum: int, _frame: Any) -> None:
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, _shutdown)
    signal.signal(signal.SIGINT, _shutdown)

    print(f"[bgm-archive] listening on {args.host}:{args.port} archive={args.archive_db} auth={'on' if origin_key else 'off'}", flush=True)
    try:
        server.serve_forever(poll_interval=0.5)
    finally:
        server.server_close()
        engine.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
