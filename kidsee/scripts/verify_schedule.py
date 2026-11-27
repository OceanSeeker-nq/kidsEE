#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
校验：打出来的 .kidsee 包里的 schedule，是否与官方《每日播放表》逐行一致。

逐字段比对 (day, seq) -> 集名。任何差异都会打印出来并以非 0 退出。

用法：
    python verify_schedule.py --official "E:\\video-res\\07_官方数据" \\
        --packages "E:\\video-res\\out\\official-pack"
"""
import argparse
import csv
import json
import os
import sys
import zipfile

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass


def read_official(official_dir, max_days=0):
    """返回 {(level, day, seq): 集名}

    max_days > 0 时只取前 N 天 —— 用于校验「只装了前 N 天」的裁剪包。
    """
    path = os.path.join(official_dir, "02_排课数据", "每日播放表.csv")
    out = {}
    with open(path, "r", encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            phase = str(row.get("阶段") or "").strip()
            level = int("".join(ch for ch in phase if ch.isdigit()) or 0)
            day = int(float(row.get("天") or 0))
            seq = int(float(row.get("序号") or 0))
            title = (row.get("集名") or "").strip()
            if max_days and day > max_days:
                continue
            if level and day and title:
                out[(level, day, seq)] = title
    return out


def read_pack_schedule(pack_path):
    """从 .kidsee 里读 manifest.json 的 schedule。"""
    with zipfile.ZipFile(pack_path) as z:
        with z.open("manifest.json") as f:
            manifest = json.load(f)
    out = {}
    for item in manifest.get("schedule", []):
        level = int(item.get("level") or 0)
        day = int(item.get("day") or 0)
        seq = int(item.get("seq") or 0)
        title = (item.get("episode") or "").strip()
        if level and day and title:
            out[(level, day, seq)] = title
    return out, manifest


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--official", default=r"E:\video-res\07_官方数据")
    ap.add_argument("--packages", default=r"E:\video-res\out\official-pack")
    ap.add_argument("--max-days", type=int, default=0,
                    help="只校验前 N 天（与 build_resource.py --max-days 对应）")
    args = ap.parse_args()

    official = read_official(args.official, args.max_days)
    if args.max_days:
        print(f"（只校验前 {args.max_days} 天）")
    print(f"官方排课总行数：{len(official)}")

    packs = sorted(
        f for f in os.listdir(args.packages) if f.lower().endswith(".kidsee")
    )
    if not packs:
        raise SystemExit(f"{args.packages} 里没有 .kidsee")

    all_ok = True
    for fn in packs:
        pack_path = os.path.join(args.packages, fn)
        try:
            pack_sched, manifest = read_pack_schedule(pack_path)
        except Exception as e:
            print(f"\n[{fn}] 读取失败：{e}")
            all_ok = False
            continue

        if not pack_sched:
            print(f"\n[{fn}] 没有排课（跳过）")
            continue

        levels = sorted({k[0] for k in pack_sched})
        print(f"\n[{fn}]  {os.path.getsize(pack_path)/1024/1024:.1f} MB  "
              f"阶段={levels}  排课={len(pack_sched)} 行  "
              f"内容={len(manifest.get('contents', []))}  "
              f"集={sum(len(c.get('episodes', [])) for c in manifest.get('contents', []))}")

        for level in levels:
            expected = {k: v for k, v in official.items() if k[0] == level}
            actual = {k: v for k, v in pack_sched.items() if k[0] == level}

            missing = sorted(set(expected) - set(actual))
            extra = sorted(set(actual) - set(expected))
            mismatched = sorted(
                k for k in set(expected) & set(actual) if expected[k] != actual[k]
            )

            days = sorted({k[1] for k in expected})
            print(f"  P{level}: 官方 {len(expected)} 行 / 包内 {len(actual)} 行  "
                  f"天数={len(days)}  缺={len(missing)} 多={len(extra)} 不一致={len(mismatched)}")

            if missing:
                all_ok = False
                for k in missing[:5]:
                    print(f"    MISSING day{k[1]}.seq{k[2]} {expected[k]}")
            if extra:
                all_ok = False
                for k in extra[:5]:
                    print(f"    EXTRA   day{k[1]}.seq{k[2]} {actual[k]}")
            if mismatched:
                all_ok = False
                for k in mismatched[:5]:
                    print(f"    DIFF    day{k[1]}.seq{k[2]}: "
                          f"官方「{expected[k]}」 vs 包内「{actual[k]}」")

    print()
    if all_ok:
        print("[PASS] 所有包的排课与官方数据逐行一致")
    else:
        print("[FAIL] 存在差异，见上方明细")
        sys.exit(1)


if __name__ == "__main__":
    main()
