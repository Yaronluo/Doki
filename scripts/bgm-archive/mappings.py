"""Bangumi enum ID -> Chinese display label mappings (stdlib-only).

Supports parsing official YAML files from github.com/bangumi/common at ingest
time while shipping built-in fallbacks for anime platforms, subject relations,
character roles, and common staff positions.
"""

from __future__ import annotations

import re
import urllib.request
from typing import Any


COMMON_BASE_URL = "https://raw.githubusercontent.com/bangumi/common/master"

DEFAULT_PLATFORMS: dict[tuple[int, int], str] = {
    (2, 0): "其他",
    (2, 1): "TV",
    (2, 2): "OVA",
    (2, 3): "剧场版",
    (2, 4): "短片",
    (2, 5): "WEB",
    (2, 2006): "动态漫画",
    (1, 0): "其他",
    (1, 1001): "漫画",
    (1, 1002): "小说",
    (1, 1003): "画集",
    (1, 1004): "绘本",
    (1, 1005): "写真",
    (1, 1006): "公式书",
    (3, 3001): "专辑",
    (3, 3002): "广播剧",
    (4, 4001): "游戏",
    (4, 4002): "软件",
    (4, 4003): "DLC",
    (6, 1): "日剧",
    (6, 2): "欧美剧",
    (6, 3): "华语剧",
    (6, 6001): "电视剧",
    (6, 6002): "电影",
    (6, 6003): "演出",
    (6, 6004): "综艺",
}

DEFAULT_RELATIONS: dict[int, str] = {
    1: "改编",
    2: "前传",
    3: "续集",
    4: "总集篇",
    5: "全集",
    6: "番外篇",
    7: "角色出演",
    8: "相同世界观",
    9: "不同世界观",
    10: "不同演绎",
    11: "衍生",
    12: "主线故事",
    14: "联动",
    99: "其他",
    1002: "系列",
    1003: "单行本",
    1004: "画集",
    1005: "前传",
    1006: "续集",
    1007: "番外篇",
    1008: "主线故事",
    1010: "不同版本",
    1011: "角色出演",
    1012: "相同世界观",
    1013: "不同世界观",
    1014: "联动",
    1015: "不同演绎",
    1099: "其他",
    3001: "原声集",
    3002: "角色歌",
    3003: "片头曲",
    3004: "片尾曲",
    3005: "插入歌",
    3006: "印象曲",
    3007: "广播剧",
    3099: "其他",
}

CHARACTER_ROLES: dict[int, str] = {
    1: "主角",
    2: "配角",
    3: "客串",
    4: "闲角",
    5: "旁白",
}

DEFAULT_STAFFS: dict[int, str] = {
    1: "原作",
    2: "导演",
    3: "脚本",
    4: "分镜",
    5: "演出",
    6: "音乐",
    7: "人物原案",
    8: "人物设定",
    9: "构图",
    10: "系列构成",
    11: "美术监督",
    13: "色彩设计",
    14: "总作画监督",
    15: "作画监督",
    16: "机械设定",
    17: "摄影监督",
    18: "监修",
    19: "道具设计",
    20: "原画",
    21: "第二原画",
    22: "动画检查",
    23: "助理制片人",
    24: "制作",
    25: "背景美术",
    26: "色彩指定",
    27: "数码绘图",
    28: "剪辑",
    29: "原案",
    30: "主题歌编曲",
    31: "主题歌作曲",
    32: "主题歌作词",
    33: "主题歌演出",
    34: "插入歌演出",
    35: "企画",
    36: "企划制作人",
    37: "制作管理",
    38: "宣传",
    39: "录音",
    40: "录音助理",
    41: "系列监督",
    42: "製作",
    43: "设定",
    44: "音响监督",
    45: "音响",
    46: "音效",
    47: "特效",
    48: "配音监督",
    49: "联合导演",
    50: "背景设定",
    51: "补间动画",
    52: "执行制片人",
    53: "助理制片人",
    54: "制片人",
    55: "音乐助理",
    56: "动画制作",
    57: "CG 导演",
    58: "美术设计",
    59: "副导演",
    60: "OP・ED 分镜",
    61: "3DCG",
    62: "制作协力",
    63: "动作作画监督",
    64: "监制",
    65: "协力",
    66: "摄影",
    67: "制作进行",
    68: "音乐制作",
    69: "特别鸣谢",
    70: "动画制片人",
    71: "美术设计",
    72: "副导演",
    74: "总导演",
    75: "3DCG 导演",
    76: "联合制片人",
    77: "出品",
    89: "主演出",
}


def parse_id_cn_yaml(text: str) -> dict[int, str]:
    """Extract numeric ID -> Chinese label pairs from bangumi/common YAML files."""
    mapping: dict[int, str] = {}
    current_id: int | None = None
    id_line_re = re.compile(r"^\s{6}(\d+):\s*$")
    cn_line_re = re.compile(r'^\s{8}cn:\s*"([^"]*)"')
    cn_single_re = re.compile(r"^\s{8}cn:\s*'([^']*)'")
    cn_bare_re = re.compile(r"^\s{8}cn:\s*([^\s#].*?)\s*$")
    en_line_re = re.compile(r'^\s{8}en:\s*"([^"]*)"')

    en_fallback: dict[int, str] = {}
    for line in text.splitlines():
        m_id = id_line_re.match(line)
        if m_id:
            current_id = int(m_id.group(1))
            continue
        if current_id is None:
            continue
        m_cn = cn_line_re.match(line) or cn_single_re.match(line)
        if m_cn:
            val = m_cn.group(1).strip()
            if val:
                mapping[current_id] = val
            continue
        m_bare = cn_bare_re.match(line)
        if m_bare:
            val = m_bare.group(1).strip().strip('"').strip("'")
            if val:
                mapping[current_id] = val
            continue
        m_en = en_line_re.match(line)
        if m_en:
            val = m_en.group(1).strip()
            if val:
                en_fallback[current_id] = val

    for item_id, label in en_fallback.items():
        mapping.setdefault(item_id, label)
    return mapping


def load_common_mappings(timeout: float = 12.0, offline: bool = False) -> dict[str, dict[Any, str]]:
    """Fetch fresh ID->CN label maps from bangumi/common, falling back cleanly."""
    relations = dict(DEFAULT_RELATIONS)
    staffs = dict(DEFAULT_STAFFS)
    platforms = dict(DEFAULT_PLATFORMS)

    if not offline:
        for fname, target in (
            ("subject_relations.yml", relations),
            ("subject_staffs.yml", staffs),
        ):
            try:
                req = urllib.request.Request(
                    f"{COMMON_BASE_URL}/{fname}",
                    headers={"User-Agent": "doki-bgm-archive/1.0"},
                )
                with urllib.request.urlopen(req, timeout=timeout) as resp:
                    text = resp.read().decode("utf-8", errors="replace")
                parsed = parse_id_cn_yaml(text)
                target.update(parsed)
            except Exception:
                pass

    return {
        "platforms": platforms,
        "relations": relations,
        "staffs": staffs,
        "character_roles": dict(CHARACTER_ROLES),
    }


def platform_label(subject_type: int, platform_id: int | None, platforms: dict[tuple[int, int], str]) -> str:
    if platform_id is None:
        return "其他"
    return platforms.get((subject_type, platform_id)) or DEFAULT_PLATFORMS.get((subject_type, platform_id), "其他")
