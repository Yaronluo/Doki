"""Unit tests for scripts/bgm-archive (wiki_parser, mappings, ingest, server)."""

from __future__ import annotations

import json
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "bgm-archive"))

import ingest  # noqa: E402
import mappings  # noqa: E402
import server  # noqa: E402
import wiki_parser  # noqa: E402


def _make_sample_dump(zip_path: Path) -> None:
    subjects = [
        {
            "id": 8,
            "type": 2,
            "name": "コードギアス 反逆のルルーシュR2",
            "name_cn": "Code Geass 反叛的鲁路修R2",
            "platform": 1,
            "nsfw": False,
            "date": "2008-04-06",
            "summary": "经典机战神作",
            "score": 8.3,
            "rank": 84,
            "score_details": {"8": 6000, "9": 5000, "10": 3000},
            "favorite": {"wish": 2500, "done": 30000, "doing": 500, "on_hold": 400, "dropped": 100},
            "tags": [{"name": "原创", "count": 1686}, {"name": "机战", "count": 859}, {"name": "SUNRISE", "count": 2394}],
            "meta_tags": ["机战", "TV", "日本", "原创"],
            "infobox": "{{Infobox animanga/TVAnime\r\n|中文名= Code Geass 反叛的鲁路修R2\r\n|别名={\r\n[叛逆的鲁路修R2]\r\n[英文名|Code Geass R2]\r\n}\r\n|话数= 25\r\n}}",
        },
        {
            "id": 9,
            "type": 2,
            "name": "コードギアス 反逆のルルーシュ",
            "name_cn": "反叛的鲁路修",
            "platform": 1,
            "nsfw": False,
            "date": "2006-10-05",
            "summary": "第一季",
            "score": 8.2,
            "rank": 102,
            "score_details": {"8": 4000, "9": 3000},
            "favorite": {"wish": 1500, "done": 25000, "doing": 300, "on_hold": 200, "dropped": 50},
            "tags": [{"name": "原创", "count": 1500}, {"name": "机战", "count": 900}],
            "meta_tags": ["机战", "TV", "原创"],
            "infobox": "{{Infobox animanga/TVAnime\r\n|话数= 25\r\n}}",
        },
        {
            "id": 400602,
            "type": 2,
            "name": "葬送のフリーレン",
            "name_cn": "葬送的芙莉莲",
            "platform": 1,
            "nsfw": False,
            "date": "2023-09-29",
            "summary": "勇者一行打倒魔王之后的故事",
            "score": 8.5,
            "rank": 18,
            "score_details": {"8": 5000, "9": 8000, "10": 6000},
            "favorite": {"wish": 6000, "done": 20000, "doing": 3000, "on_hold": 500, "dropped": 100},
            "tags": [{"name": "奇幻", "count": 4000}, {"name": "治愈", "count": 3200}],
            "meta_tags": ["奇幻", "TV", "漫画改", "日本"],
            "infobox": "{{Infobox animanga/TVAnime\r\n|别名={\r\n[Frieren]\r\n}\r\n|话数= 28\r\n}}",
        },
        {
            "id": 999999,
            "type": 2,
            "name": "NSFW Entry",
            "name_cn": "成人条目",
            "platform": 2,
            "nsfw": True,
            "date": "2024-01-01",
            "summary": "hidden",
            "score": 7.0,
            "rank": 0,
            "score_details": {"7": 50},
            "favorite": {"wish": 10, "done": 20, "doing": 5, "on_hold": 0, "dropped": 0},
            "tags": [{"name": "奇幻", "count": 10}],
            "meta_tags": ["奇幻"],
            "infobox": "",
        },
        {
            "id": 500001,
            "type": 4,
            "name": "Frieren Game",
            "name_cn": "芙莉莲游戏",
            "platform": 4001,
            "nsfw": False,
            "date": "2025-05-01",
            "summary": "",
        },
    ]
    episodes = [
        {"id": 101, "subject_id": 400602, "type": 0, "sort": 1, "name": "冒険の終わり", "name_cn": "冒险的终点", "airdate": "2023-09-29", "duration": "00:24:00", "description": "第一集简介", "disc": 0},
        {"id": 102, "subject_id": 400602, "type": 0, "sort": 2, "name": "別に魔法じゃなくたって…", "name_cn": "那又不是魔法", "airdate": "2023-09-29", "duration": "00:24:00", "description": "", "disc": 0},
        {"id": 103, "subject_id": 400602, "type": 2, "sort": 1, "name": "勇者", "name_cn": "OP", "airdate": "", "duration": "", "description": "", "disc": 0},
    ]
    persons = [
        {
            "id": 48406,
            "name": "ジェイアール東日本企画",
            "type": 2,
            "career": ["producer"],
            "summary": "JR东日本旗下广告代理商",
            "infobox": "{{Infobox Crt\r\n|简体中文名= JR东日本企划\r\n|别名={\r\n[英文名|JR East Marketing & Communications,Inc.]\r\n[昵称|jeki]\r\n}\r\n|生日= 1988年5月9日\r\n}}",
            "comments": 2,
            "collects": 10,
        },
        {
            "id": 5001,
            "name": "種﨑敦美",
            "type": 1,
            "career": ["seiyu"],
            "summary": "日本女性声优",
            "infobox": "{{Infobox Crt\r\n|简体中文名= 种崎敦美\r\n|性别= 女\r\n}}",
            "comments": 50,
            "collects": 800,
        },
    ]
    characters = [
        {
            "id": 9001,
            "role": 1,
            "name": "フリーレン",
            "summary": "精灵魔法使",
            "infobox": "{{Infobox Crt\r\n|简体中文名= 芙莉莲\r\n|别名={\r\n[英文名|Frieren]\r\n}\r\n}}",
            "comments": 100,
            "collects": 5000,
        },
    ]
    subject_relations = [
        {"subject_id": 8, "related_subject_id": 9, "relation_type": 2, "order": 0},
        {"subject_id": 9, "related_subject_id": 8, "relation_type": 3, "order": 0},
    ]
    subject_persons = [
        {"subject_id": 400602, "person_id": 48406, "position": 35, "appear_eps": ""},
        {"subject_id": 8, "person_id": 48406, "position": 56, "appear_eps": ""},
    ]
    subject_characters = [
        {"subject_id": 400602, "character_id": 9001, "type": 1, "order": 0},
    ]
    person_characters = [
        {"person_id": 5001, "subject_id": 400602, "character_id": 9001, "summary": ""},
        {"person_id": 5001, "subject_id": 500001, "character_id": 9001, "summary": ""},
    ]

    files = {
        "subject.jsonlines": subjects,
        "episode.jsonlines": episodes,
        "person.jsonlines": persons,
        "character.jsonlines": characters,
        "subject-relations.jsonlines": subject_relations,
        "subject-persons.jsonlines": subject_persons,
        "subject-characters.jsonlines": subject_characters,
        "person-characters.jsonlines": person_characters,
    }
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for fname, rows in files.items():
            content = "\n".join(json.dumps(r, ensure_ascii=False) for r in rows) + "\n"
            zf.writestr(fname, content.encode("utf-8"))


class BangumiArchiveTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.tmpdir = tempfile.TemporaryDirectory()
        base = Path(cls.tmpdir.name)
        cls.zip_path = base / "dump-test.zip"
        cls.archive_db = base / "archive.db"
        cls.cache_db = base / "cache.db"
        _make_sample_dump(cls.zip_path)
        cls.stats = ingest.build_archive_db(cls.zip_path, cls.archive_db, archive_version="test-2026", offline=True)
        cls.engine = server.ArchiveEngine(
            cls.archive_db,
            cls.cache_db,
            enable_live_upstream=False,
            enable_image_resolve=False,
        )

    @classmethod
    def tearDownClass(cls) -> None:
        cls.engine.close()
        cls.tmpdir.cleanup()

    def test_wiki_parser_scalar_and_pairs(self) -> None:
        raw = "{{Infobox Crt\r\n|简体中文名= JR东日本企划\r\n|别名={\r\n[英文名|JR East Marketing]\r\n[jeki]\r\n[空项|]\r\n}\r\n|话数= 25话\r\n}}"
        parsed = wiki_parser.parse_infobox(raw)
        self.assertEqual(parsed[0], {"key": "简体中文名", "value": "JR东日本企划"})
        self.assertEqual(
            parsed[1],
            {"key": "别名", "value": [{"k": "英文名", "v": "JR East Marketing"}, {"v": "jeki"}]},
        )
        self.assertEqual(wiki_parser.extract_infobox_eps(parsed), 25)
        aliases = wiki_parser.extract_infobox_aliases(parsed)
        self.assertIn("JR East Marketing", aliases)
        self.assertIn("jeki", aliases)

    def test_mappings_yaml_parser(self) -> None:
        sample = '      2:\n        en: "Director"\n        cn: "导演"\n      56:\n        en: "Animation Production"\n        cn: "动画制作"\n'
        parsed = mappings.parse_id_cn_yaml(sample)
        self.assertEqual(parsed[2], "导演")
        self.assertEqual(parsed[56], "动画制作")

    def test_search_subjects_filters_short_keyword_and_nsfw(self) -> None:
        # Short 2-char keyword uses LIKE fallback cleanly
        status, _, data, src = self.engine.handle_request(
            "POST",
            "/v0/search/subjects?limit=10&offset=0",
            json.dumps({"keyword": "芙莉", "sort": "match", "filter": {"type": [2], "nsfw": False}}).encode("utf-8"),
        )
        self.assertEqual(status, 200)
        self.assertEqual(src, "archive")
        payload = json.loads(data)
        self.assertEqual(payload["total"], 1)
        self.assertEqual(payload["data"][0]["id"], 400602)

        # Trigram FTS5 (>= 3 chars) + alias search
        status, _, data, _ = self.engine.handle_request(
            "POST",
            "/v0/search/subjects?limit=10&offset=0",
            json.dumps({"keyword": "Frieren", "sort": "match", "filter": {"type": [2], "nsfw": False}}).encode("utf-8"),
        )
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(data)["data"][0]["id"], 400602)

        # Tag + date + rating filters + excludes NSFW by default
        status, _, data, _ = self.engine.handle_request(
            "POST",
            "/v0/search/subjects?limit=10&offset=0",
            json.dumps(
                {
                    "keyword": "",
                    "sort": "rank",
                    "filter": {
                        "type": [2],
                        "nsfw": False,
                        "tag": ["奇幻"],
                        "air_date": [">=2023-01-01", "<2025-01-01"],
                        "rating": [">=8.0"],
                        "rating_count": [">=1000"],
                    },
                }
            ).encode("utf-8"),
        )
        self.assertEqual(status, 200)
        ids = [item["id"] for item in json.loads(data)["data"]]
        self.assertEqual(ids, [400602])

    def test_search_persons_and_studio_works(self) -> None:
        status, _, data, _ = self.engine.handle_request(
            "POST",
            "/v0/search/persons?limit=10&offset=0",
            json.dumps({"keyword": "jeki", "filter": {"career": ["producer"]}}).encode("utf-8"),
        )
        self.assertEqual(status, 200)
        persons = json.loads(data)["data"]
        self.assertEqual(len(persons), 1)
        self.assertEqual(persons[0]["id"], 48406)
        self.assertEqual(persons[0]["name_cn"], "JR东日本企划")

        # Simplified Chinese query matches Japanese kanji person record (种崎敦美 -> 種﨑敦美 / 种崎)
        self.assertIn("高橋李依", server._keyword_cjk_variants("高桥李依"))
        self.assertIn("早見沙織", server._keyword_cjk_variants("早见沙织"))
        self.assertIn("花澤香菜", server._keyword_cjk_variants("花泽香菜"))
        self.assertIn("沢城みゆき", server._keyword_cjk_variants("泽城みゆき"))

        # Character search: short LIKE + FTS5 trigram + alias
        status, _, char_raw, src = self.engine.handle_request(
            "POST",
            "/v0/search/characters?limit=10&offset=0",
            json.dumps({"keyword": "芙莉"}).encode("utf-8"),
        )
        self.assertEqual(status, 200)
        self.assertEqual(src, "archive")
        chars = json.loads(char_raw)["data"]
        self.assertEqual(len(chars), 1)
        self.assertEqual(chars[0]["id"], 9001)
        self.assertEqual(chars[0]["name_cn"], "芙莉莲")

        status, _, char_alias_raw, _ = self.engine.handle_request(
            "POST",
            "/v0/search/characters?limit=10&offset=0",
            json.dumps({"keyword": "Frieren"}).encode("utf-8"),
        )
        self.assertEqual(status, 200)
        self.assertEqual([c["id"] for c in json.loads(char_alias_raw)["data"]], [9001])

        # Studio detail + works
        status, _, detail_raw, src = self.engine.handle_request("GET", "/v0/persons/48406")
        self.assertEqual(status, 200)
        self.assertEqual(src, "archive")
        detail = json.loads(detail_raw)
        self.assertEqual(detail["name"], "ジェイアール東日本企画")
        self.assertTrue(any(item["key"] == "别名" for item in detail["infobox"]))

        status, _, works_raw, _ = self.engine.handle_request("GET", "/v0/persons/48406/subjects")
        self.assertEqual(status, 200)
        works = json.loads(works_raw)
        self.assertEqual([w["id"] for w in works], [400602, 8])
        self.assertEqual(works[0]["staff"], "企画")
        self.assertEqual(works[1]["staff"], "动画制作")

    def test_subject_detail_relations_episodes_credits_and_cast(self) -> None:
        # Detail
        status, _, raw, _ = self.engine.handle_request("GET", "/v0/subjects/8")
        self.assertEqual(status, 200)
        subj = json.loads(raw)
        self.assertEqual(subj["eps"], 25)
        self.assertEqual(subj["collection"]["collect"], 30000)
        self.assertEqual(subj["rating"]["rank"], 84)

        # Relations
        status, _, rel_raw, _ = self.engine.handle_request("GET", "/v0/subjects/8/subjects")
        self.assertEqual(status, 200)
        rels = json.loads(rel_raw)
        self.assertEqual(len(rels), 1)
        self.assertEqual(rels[0]["id"], 9)
        self.assertEqual(rels[0]["relation"], "前传")

        # Episodes filtered by type=0
        status, _, ep_raw, _ = self.engine.handle_request("GET", "/v0/episodes?subject_id=400602&type=0&limit=100&offset=0")
        self.assertEqual(status, 200)
        ep_page = json.loads(ep_raw)
        self.assertEqual(ep_page["total"], 2)
        self.assertEqual(ep_page["data"][0]["desc"], "第一集简介")

        # Subject characters + voice actor
        status, _, chars_raw, _ = self.engine.handle_request("GET", "/v0/subjects/400602/characters")
        self.assertEqual(status, 200)
        chars = json.loads(chars_raw)
        self.assertEqual(chars[0]["id"], 9001)
        self.assertEqual(chars[0]["relation"], "主角")
        self.assertEqual(chars[0]["actors"][0]["id"], 5001)

        # Character persons preserves cross-media anime + game subject_type
        status, _, cast_raw, _ = self.engine.handle_request("GET", "/v0/characters/9001/persons")
        self.assertEqual(status, 200)
        cast = json.loads(cast_raw)
        self.assertEqual(sorted(c["subject_type"] for c in cast), [2, 4])

    def test_private_routes_refused_and_origin_key_enforced(self) -> None:
        status, _, _, _ = self.engine.handle_request("GET", "/v0/me")
        self.assertEqual(status, 403)
        status, _, _, _ = self.engine.handle_request("GET", "/v0/users/demo/collections")
        self.assertEqual(status, 403)

        # HTTP server key enforcement
        httpd = server.BangumiArchiveHTTPServer(("127.0.0.1", 0), self.engine, origin_key="secret-token-123")
        port = httpd.server_address[1]
        thread = threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        thread.start()
        try:
            with self.assertRaises(urllib.error.HTTPError) as ctx:
                urllib.request.urlopen(f"http://127.0.0.1:{port}/bgm-origin/_health", timeout=3)
            self.assertEqual(ctx.exception.code, 404)

            req = urllib.request.Request(
                f"http://127.0.0.1:{port}/bgm-origin/_health",
                headers={"X-Doki-Origin-Key": "secret-token-123"},
            )
            with urllib.request.urlopen(req, timeout=3) as resp:
                self.assertEqual(resp.status, 200)
                health = json.loads(resp.read().decode("utf-8"))
                self.assertTrue(health["ok"])
                self.assertEqual(health["archive_version"], "test-2026")
        finally:
            httpd.shutdown()
            httpd.server_close()

    def test_image_harvesting_enriches_archive_responses(self) -> None:
        self.engine._harvest_images_from_payload(
            "/v0/subjects/400602",
            {"id": 400602, "images": {"large": "https://lain.bgm.tv/pic/cover/l/13/c5/400602_ZI8Y9.jpg"}},
        )
        status, _, raw, _ = self.engine.handle_request("GET", "/v0/subjects/400602")
        self.assertEqual(status, 200)
        subj = json.loads(raw)
        self.assertEqual(subj["images"]["large"], "https://lain.bgm.tv/pic/cover/l/13/c5/400602_ZI8Y9.jpg")
        self.assertEqual(subj["images"]["common"], "https://lain.bgm.tv/pic/cover/c/13/c5/400602_ZI8Y9.jpg")

    def test_upstream_circuit_breaker_opens_after_consecutive_failures(self) -> None:
        self.assertFalse(self.engine._is_cb_open("episodes"))
        self.engine._record_cb_result("episodes", False)
        self.assertFalse(self.engine._is_cb_open("episodes"))
        self.engine._record_cb_result("episodes", False)
        self.assertTrue(self.engine._is_cb_open("episodes"))
        self.assertFalse(self.engine._is_cb_open("subjects"))
        self.engine._record_cb_result("episodes", True)
        self.assertFalse(self.engine._is_cb_open("episodes"))


if __name__ == "__main__":
    unittest.main()
