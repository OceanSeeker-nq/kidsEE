#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
从「原始素材」目录构建一个 by-phase 阶段目录（P{n}），供 build_resource.py 打包。

适用场景：某个阶段（比如 P13）还没有 dist/by-phase 产物，只有 mp4 / 字幕 / 封面。
本脚本会：
  1. 把 mp4 转成 HLS（index.m3u8 + seg_xxxxx.ts），目录结构与 P1 完全一致
  2. 复制字幕（srt/vtt）与封面
  3. 生成 content.csv（跟 P1 同表头）
  4. 生成 words.csv（表头同 P1；没有词表时留空占位，不影响排课）
  5. 排课**不在这里做** —— 由 build_resource.py --official 从官方数据读取

素材目录约定（官方数据的实际布局）：
    <media>/<系列>/<季>/<集名>.mp4          视频
    <subtitles>/<系列>/<季>/<集名>.srt      字幕（可选）
    <covers>/<系列>/<季>/<集名>.png         封面（可选，jpg 也认）

用法：
    python build_phase_from_media.py \\
        --phase P13 \\
        --series "小猪佩奇" --season "第一季 英文版" \\
        --media "E:\\video-res\\mp4" \\
        --covers "E:\\video-res\\04_封面" \\
        --subtitles "E:\\video-res\\05_字幕" \\
        --out "E:\\video-res\\dist\\by-phase\\P13"
"""
import argparse
import csv
import os
import re
import shutil
import subprocess
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

IMG_EXTS = [".png", ".webp", ".jpg", ".jpeg"]


def slugify(text: str) -> str:
    """集名 -> 目录名：小写、空格转 -、去掉不安全字符。与 P1 命名一致。"""
    s = text.strip().lower()
    s = s.replace("'", "").replace("\u2019", "").replace("\u2018", "")
    s = re.sub(r"[^0-9a-z\u4e00-\u9fff]+", "-", s)
    s = re.sub(r"-{2,}", "-", s).strip("-")
    return s


def find_file(directory: str, stem: str, exts):
    """在目录里按 stem 找文件（大小写不敏感），返回完整路径或 None。"""
    if not directory or not os.path.isdir(directory):
        return None
    wanted = {f"{stem}{e}".lower() for e in exts}
    for fn in os.listdir(directory):
        if fn.lower() in wanted:
            return os.path.join(directory, fn)
    return None


def to_hls(ffmpeg: str, src: str, out_dir: str, seg_seconds: int = 4):
    """把 mp4 转成 HLS：index.m3u8 + seg_00000.ts ..."""
    os.makedirs(out_dir, exist_ok=True)
    m3u8 = os.path.join(out_dir, "index.m3u8")
    cmd = [
        ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
        "-i", src,
        "-c", "copy",
        "-f", "hls",
        "-hls_time", str(seg_seconds),
        "-hls_playlist_type", "vod",
        "-hls_segment_filename", os.path.join(out_dir, "seg_%05d.ts"),
        m3u8,
    ]
    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        # copy 失败（编码不兼容）→ 重编码
        cmd_fallback = [
            ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
            "-i", src,
            "-c:v", "libx264", "-preset", "veryfast", "-crf", "23",
            "-c:a", "aac", "-b:a", "128k",
            "-f", "hls",
            "-hls_time", str(seg_seconds),
            "-hls_playlist_type", "vod",
            "-hls_segment_filename", os.path.join(out_dir, "seg_%05d.ts"),
            m3u8,
        ]
        result = subprocess.run(cmd_fallback, capture_output=True, text=True)
        if result.returncode != 0:
            return False, (result.stderr or "").strip()[:300]
    return True, ""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--phase", required=True, help="阶段名，如 P13")
    ap.add_argument("--series", required=True, help="系列名（与官方一致），如 小猪佩奇")
    ap.add_argument("--season", required=True, help="季名，如 第一季 英文版")
    ap.add_argument("--media", required=True, help="mp4 根目录（<media>/<系列>/<季>/）")
    ap.add_argument("--covers", default="", help="封面根目录")
    ap.add_argument("--subtitles", default="", help="字幕根目录")
    ap.add_argument("--out", required=True, help="输出阶段目录")
    ap.add_argument("--ffmpeg", default="ffmpeg", help="ffmpeg 路径")
    ap.add_argument("--seg-seconds", type=int, default=4)
    ap.add_argument("--skip-video", action="store_true",
                    help="跳过转码（只生成 CSV，用于先验证排课映射）")
    args = ap.parse_args()

    level = int(re.search(r"(\d+)", args.phase).group(1))
    series_slug = slugify(args.series)
    season_slug = slugify(args.season)

    video_dir = os.path.join(args.media, args.series, args.season)
    if not os.path.isdir(video_dir):
        raise SystemExit(f"找不到视频目录：{video_dir}")

    cover_dir = os.path.join(args.covers, args.series, args.season) if args.covers else ""
    sub_dir = os.path.join(args.subtitles, args.series, args.season) if args.subtitles else ""

    os.makedirs(args.out, exist_ok=True)
    hls_root = os.path.join(args.out, "hls", series_slug, season_slug)
    cover_root = os.path.join(args.out, "cover", series_slug, season_slug)
    sub_root = os.path.join(args.out, "subtitle", series_slug, season_slug)

    mp4s = sorted(fn for fn in os.listdir(video_dir) if fn.lower().endswith(".mp4"))
    if not mp4s:
        raise SystemExit(f"{video_dir} 里没有 mp4")

    print(f"[{args.phase}] 发现 {len(mp4s)} 个视频（level={level}）")
    os.makedirs(hls_root, exist_ok=True)

    rows = []
    ok_count = 0
    fail = []

    for idx, fn in enumerate(mp4s, 1):
        title = os.path.splitext(fn)[0]
        ep_slug = slugify(title)
        src = os.path.join(video_dir, fn)

        hls_rel = f"hls/{series_slug}/{season_slug}/{ep_slug}/index.m3u8"
        if not args.skip_video:
            ok, err = to_hls(
                args.ffmpeg, src,
                os.path.join(hls_root, ep_slug),
                args.seg_seconds,
            )
            if not ok:
                print(f"  [{idx}/{len(mp4s)}] X {title}: {err}")
                fail.append(title)
                continue
            ok_count += 1

        # ---- 封面 ----
        cov_rel = ""
        cov = find_file(cover_dir, title, IMG_EXTS)
        if cov:
            os.makedirs(cover_root, exist_ok=True)
            ext = os.path.splitext(cov)[1].lower()
            shutil.copy2(cov, os.path.join(cover_root, ep_slug + ext))
            cov_rel = f"cover/{series_slug}/{season_slug}/{ep_slug}{ext}"

        # ---- 字幕 ----
        sub_rel = ""
        sub = find_file(sub_dir, title, [".srt", ".vtt"])
        if sub:
            os.makedirs(sub_root, exist_ok=True)
            ext = os.path.splitext(sub)[1].lower()
            shutil.copy2(sub, os.path.join(sub_root, ep_slug + ext))
            sub_rel = f"subtitle/{series_slug}/{season_slug}/{ep_slug}{ext}"

        rows.append({
            "series": args.series,
            "season": args.season,
            "episode": title,
            "series_slug": series_slug,
            "season_slug": season_slug,
            "episode_slug": ep_slug,
            "video_id": "",
            "content_id": "",
            "size_mb": "",
            "hls": hls_rel,
            "video": f"media/{series_slug}/{season_slug}/{ep_slug}.mp4",
        })

        if not args.skip_video:
            print(f"  [{idx}/{len(mp4s)}] OK {title}")

    # ---- content.csv（表头与 P1 完全一致） ----
    content_path = os.path.join(args.out, "content.csv")
    fieldnames = [
        "series", "season", "episode", "series_slug", "season_slug",
        "episode_slug", "video_id", "content_id", "size_mb", "hls", "video",
    ]
    with open(content_path, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fieldnames)
        w.writeheader()
        for r in rows:
            w.writerow({k: r[k] for k in fieldnames})

    # ---- words.csv（空壳占位） ----
    words_path = os.path.join(args.out, "words.csv")
    with open(words_path, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.writer(f)
        w.writerow([
            "word", "slug", "word_cn", "cambridge_level", "type",
            "core_flag", "times", "image", "audio",
        ])

    print()
    print(f"[OK] content.csv -> {content_path}  ({len(rows)} 集)")
    print(f"[OK] words.csv   -> {words_path}  (占位，0 词)")
    if fail:
        print(f"[!] 转码失败 {len(fail)} 集：{fail[:5]}")
    if not args.skip_video:
        print(f"[OK] HLS 完成 {ok_count}/{len(mp4s)}")
    print()
    print("下一步：")
    print(f'  python build_resource.py --root "{os.path.dirname(args.out)}" '
          f'--out E:\\video-res\\out\\official-pack '
          f'--phases {args.phase} --official "E:\\video-res\\07_官方数据"')


if __name__ == "__main__":
    main()
