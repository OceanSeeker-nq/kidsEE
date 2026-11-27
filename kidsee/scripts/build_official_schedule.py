#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
从官方数据生成 kidsee 的排课（schedule）+ 每日环节，一比一对齐官方 App。

真源（唯一）：
    <official>/02_排课数据/每日播放表.csv      —— 每天播哪几集（1522 行，P1–P24）
    <official>/02_排课数据/每日环节.csv        —— 每天的环节数 / 词卡数 / 开放类型

产物：
    <out>/official_schedule.json    —— 归一化后的排课（供打包 / 校验）
    <out>/schedule_summary.json     —— 各阶段天数、集数、系列（供自检）

设计原则（照着官方来，不做任何"优化"）：
  1. `day` 直接用官方 `天`（1-based），不重排、不裁剪、不循环补全。
  2. `seq` 直接用官方 `序号`，顺序即官方播放顺序。
  3. `totalMin` 是**当天总时长**，不是单集时长。单集时长由素材 hls 的
     #EXTINF 汇总得出（见 build_resource.py）。这里额外给出 `dayTotalMin`
     以便客户端显示"今天共 20 分钟"。
  4. 集名 / 内容ID / 视频ID / 系列 / 季 全部原样保留，不做大小写或标点归一化。

用法：
    python build_official_schedule.py \
        --official "E:\\video-res\\07_官方数据" \
        --out "E:\\video-res\\out\\official"
"""
import argparse
import csv
import json
import os
import re
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass


def parse_phase_no(text: str):
    """'P13' / '13' / 13 -> 13；取不到返回 None。"""
    if text is None:
        return None
    m = re.search(r"(\d{1,2})", str(text))
    return int(m.group(1)) if m else None


def read_csv(path: str):
    with open(path, "r", encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def to_int(value, default=0):
    try:
        text = str(value).strip()
        return int(float(text)) if text else default
    except (TypeError, ValueError):
        return default


def build_schedule(official_dir: str):
    """读官方 CSV，返回 (schedule_rows, stages, warnings)。"""
    play_path = os.path.join(official_dir, "02_排课数据", "每日播放表.csv")
    stage_path = os.path.join(official_dir, "02_排课数据", "每日环节.csv")

    if not os.path.exists(play_path):
        raise SystemExit(f"找不到官方排课表：{play_path}")

    play_rows = read_csv(play_path)
    stage_rows = read_csv(stage_path) if os.path.exists(stage_path) else []

    warnings = []

    # ---- 每日环节：(phase_no, day_no) -> 环节信息 ----
    day_meta = {}
    for row in stage_rows:
        phase = parse_phase_no(row.get("phase_no"))
        day = to_int(row.get("day_no"))
        if phase is None or day <= 0:
            continue
        day_meta[(phase, day)] = {
            "lessonId": (row.get("lesson_id") or "").strip(),
            "durationMin": to_int(row.get("duration_min")),
            "stationCount": to_int(row.get("station_count")),
            "groupId": (row.get("group_id") or "").strip(),
            "openType": (row.get("open_type") or "").strip(),
            "hasExpand": (row.get("has_expand") or "").strip().lower() == "true",
            "wordCardCount": to_int(row.get("word_card_count")),
        }

    # ---- 排课：一行 = 一天里的一集 ----
    schedule = []
    for row in play_rows:
        phase = parse_phase_no(row.get("阶段"))
        day = to_int(row.get("天"))
        seq = to_int(row.get("序号"))
        title = (row.get("集名") or "").strip()
        if phase is None or day <= 0 or not title:
            continue

        meta = day_meta.get((phase, day), {})
        item = {
            "level": phase,
            "day": day,
            "seq": seq,
            "episode": title,
            "series": (row.get("系列") or "").strip(),
            "season": (row.get("季") or "").strip(),
            # 官方 ID 原样保留，便于和素材目录精确匹配
            "contentId": (row.get("内容ID") or "").strip(),
            "videoId": (row.get("视频ID") or "").strip(),
            "sortInEpisode": to_int(row.get("集内排序")),
            "coverUrl": (row.get("封面") or "").strip(),
            "coin": to_int(row.get("本条金币")),
            "wordCount": to_int(row.get("本条词数")),
            "interact": (row.get("互动游戏") or "").strip(),
            "lessonId": (row.get("lesson_id") or "").strip(),
        }
        # 当天总时长：官方是"当天合计"，每行都重复同一个值，这里保留
        day_total = to_int(row.get("当天总时长(分)"))
        if day_total > 0:
            item["dayTotalMin"] = day_total
        # 当天内容数（官方 day 内应为常数）
        day_count = to_int(row.get("当天内容数"))
        if day_count > 0:
            item["dayCount"] = day_count
        # 从这里开始是《每日环节》里的信息，补进第一条即可
        if seq == 1 and meta:
            item.update({k: v for k, v in meta.items() if v not in ("", 0, False)})

        schedule.append(item)

    # ---- 自检 ----
    by_phase = {}
    for item in schedule:
        by_phase.setdefault(item["level"], []).append(item)

    stages = {}
    for phase in sorted(by_phase):
        items = by_phase[phase]
        days = sorted({it["day"] for it in items})
        episodes = {it["episode"] for it in items}
        # 校验：每天集数是否一致
        per_day = {}
        for it in items:
            per_day.setdefault(it["day"], []).append(it)
        counts = sorted({len(v) for v in per_day.values()})
        stages[phase] = {
            "days": len(days),
            "dayRange": [days[0], days[-1]] if days else [0, 0],
            "rows": len(items),
            "uniqueEpisodes": len(episodes),
            "episodesPerDay": counts,
            "series": sorted({it["series"] for it in items}),
        }
        if len(counts) > 1:
            warnings.append(
                f"P{phase}: 每天集数不一致 {counts} —— 官方数据本身就是波动的，按官方保留"
            )

    return schedule, stages, warnings


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument(
        "--official",
        default=r"E:\video-res\07_官方数据",
        help="官方数据根目录（含 02_排课数据/）",
    )
    ap.add_argument(
        "--out",
        default=r"E:\video-res\out\official",
        help="输出目录",
    )
    args = ap.parse_args()

    schedule, stages, warnings = build_schedule(args.official)

    os.makedirs(args.out, exist_ok=True)

    sched_path = os.path.join(args.out, "official_schedule.json")
    with open(sched_path, "w", encoding="utf-8") as f:
        json.dump(schedule, f, ensure_ascii=False, indent=2)

    summary_path = os.path.join(args.out, "schedule_summary.json")
    with open(summary_path, "w", encoding="utf-8") as f:
        json.dump(
            {"stages": {str(k): v for k, v in stages.items()}, "warnings": warnings},
            f,
            ensure_ascii=False,
            indent=2,
        )

    print(f"[OK] 排课 {len(schedule)} 行 -> {sched_path}")
    print(f"[OK] 汇总 -> {summary_path}")
    print()
    print(f"{'阶段':<6}{'天数':>6}{'行数':>8}{'唯一集':>8}  每天集数      系列")
    for phase, info in stages.items():
        per_day = "/".join(str(c) for c in info["episodesPerDay"])
        series = ";".join(info["series"])
        print(
            f"P{phase:<5}{info['days']:>6}{info['rows']:>8}"
            f"{info['uniqueEpisodes']:>8}  {per_day:<12}{series}"
        )
    if warnings:
        print()
        for w in warnings:
            print(f"⚠ {w}")


if __name__ == "__main__":
    main()
