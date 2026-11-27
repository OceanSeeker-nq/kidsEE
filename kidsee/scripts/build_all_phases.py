#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
一键把 P1–P24 全部打成 .kidsee（官方排课一比一），无人值守。

做的事，按阶段循环：
  1. 从官方《每日播放表.csv》读出该阶段需要的 (系列, 季, 集名)
  2. 在素材根目录里定位每一集的视频（.mp4 / .ts），文件名做空格归一化匹配
  3. 转成 HLS（index.m3u8 + seg_xxxxx.ts），结构对齐 P1
  4. 复制封面/字幕
  5. 生成 content.csv / words.csv，写到 dist/by-phase/P{n}
  6. 调 build_resource.py --official 打包
  7. 调 verify_schedule.py 逐行校验

断点续跑：已有 index.m3u8 的集默认跳过（--force 可强制重转）。
进度写在 <out>/_progress.log，中断后重跑会从没完成的阶段继续。

用法：
    python build_all_phases.py
    python build_all_phases.py --phases P1,P2,P3
    python build_all_phases.py --skip-transcode        # 只打包+校验
    python build_all_phases.py --force                 # 全部重转
"""
import argparse
import csv
import os
import re
import shutil
import subprocess
import sys
import time

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

SCRIPTS = os.path.dirname(os.path.abspath(__file__))
IMG_EXTS = [".png", ".webp", ".jpg", ".jpeg"]
VIDEO_EXTS = [".mp4", ".ts", ".m4v", ".mkv"]


# ---------------------------------------------------------------- 工具


def norm(text: str) -> str:
    """集名归一化，抹平官方 CSV 和磁盘文件名的差异。

    已知的脏数据形态：
      * `Timmy's  Mask`（双空格）、`Revving Up `（尾空格）
      * `Are You Hungry?` → 磁盘上是 `Are You Hungry_.mp4`
        （Windows 不允许文件名带 `?`，当初抓取时被替换成了 `_`）
    """
    s = re.sub(r"\s+", " ", (text or "").strip()).lower()
    # 把 Windows 非法字符及其替身统一成 `_`，两边就对得上了
    s = re.sub(r"[?*\"<>|\\/:]", "_", s)
    return s


def slugify(text: str) -> str:
    s = norm(text)
    s = s.replace("'", "").replace("\u2019", "").replace("\u2018", "")
    s = re.sub(r"[^0-9a-z\u4e00-\u9fff]+", "-", s)
    s = re.sub(r"-{2,}", "-", s).strip("-")
    return s


def index_dir(directory: str, exts):
    """目录 -> {归一化文件名(不含扩展名): 完整路径}。只跑一次，后续 O(1) 查。"""
    out = {}
    if not directory or not os.path.isdir(directory):
        return out
    for fn in os.listdir(directory):
        stem, ext = os.path.splitext(fn)
        if ext.lower() in exts:
            out.setdefault(norm(stem), os.path.join(directory, fn))
    return out


def log(progress_path: str, message: str):
    line = f"[{time.strftime('%H:%M:%S')}] {message}"
    print(line, flush=True)
    try:
        with open(progress_path, "a", encoding="utf-8") as f:
            f.write(line + "\n")
    except Exception:
        pass


# ---------------------------------------------------------------- 官方数据


def read_official(official_dir: str):
    """返回 [(level, series, season, title)]，去重，按 level 分组排序。"""
    path = os.path.join(official_dir, "02_排课数据", "每日播放表.csv")
    seen = set()
    rows = []
    with open(path, "r", encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            phase = (row.get("阶段") or "").strip()
            m = re.search(r"(\d+)", phase)
            if not m:
                continue
            level = int(m.group(1))
            series = (row.get("系列") or "").strip()
            season = (row.get("季") or "").strip()
            title = (row.get("集名") or "").strip()
            if not title:
                continue
            key = (level, norm(series), norm(season), norm(title))
            if key in seen:
                continue
            seen.add(key)
            rows.append((level, series, season, title))
    rows.sort(key=lambda r: (r[0], r[1], r[2], r[3]))
    return rows


# ---------------------------------------------------------------- 转码


def to_hls(ffmpeg: str, src: str, out_dir: str, seg_seconds: int):
    os.makedirs(out_dir, exist_ok=True)
    m3u8 = os.path.join(out_dir, "index.m3u8")
    base = [
        ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
        "-i", src,
    ]
    tail = [
        "-f", "hls",
        "-hls_time", str(seg_seconds),
        "-hls_playlist_type", "vod",
        "-hls_segment_filename", os.path.join(out_dir, "seg_%05d.ts"),
        m3u8,
    ]
    # 先试直接 copy（快），失败再重编码
    for codec in (
        ["-c", "copy"],
        ["-c:v", "libx264", "-preset", "veryfast", "-crf", "23",
         "-c:a", "aac", "-b:a", "128k"],
    ):
        r = subprocess.run(
            base + codec + tail,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
        )
        if r.returncode == 0 and os.path.exists(m3u8):
            return True, ""
    return False, (r.stderr or "").strip()[:200]


# ---------------------------------------------------------------- 主流程


def build_phase(
    level, entries, args, progress_path, media_idx, cover_idx, sub_idx, ffmpeg
):
    phase = f"P{level}"
    phase_dir = os.path.join(args.by_phase, phase)
    print(f"\n{'='*60}\n[{phase}] {len(entries)} 集\n{'='*60}", flush=True)

    # ---- 定位素材 ----
    resolved = []
    missing = []
    for series, season, title in entries:
        key = (norm(series), norm(season))
        vid = media_idx.get(key, {}).get(norm(title))
        if not vid:
            missing.append(f"{series}/{season}/{title}")
            continue
        resolved.append((series, season, title, vid))

    if missing:
        print(f"  [!] 缺素材 {len(missing)} 集：")
        for m in missing[:10]:
            print(f"      {m}")

    if not resolved:
        return False, "没有任何素材"

    # ---- 目录 ----
    os.makedirs(phase_dir, exist_ok=True)
    content_rows = []

    for i, (series, season, title, vid) in enumerate(resolved, 1):
        s_slug, se_slug, ep_slug = slugify(series), slugify(season), slugify(title)
        hls_dir = os.path.join(phase_dir, "hls", s_slug, se_slug, ep_slug)
        m3u8 = os.path.join(hls_dir, "index.m3u8")

        if args.skip_transcode:
            pass
        elif args.force or not os.path.exists(m3u8):
            ok, err = to_hls(ffmpeg, vid, hls_dir, args.seg_seconds)
            if not ok:
                print(f"  [{i}/{len(resolved)}] X {title}: {err}")
                continue
            print(f"  [{i}/{len(resolved)}] OK {title}", flush=True)
        else:
            print(f"  [{i}/{len(resolved)}] -- 已存在 {title}", flush=True)

        # 封面
        cov_rel = ""
        cov = cover_idx.get((norm(series), norm(season)), {}).get(norm(title))
        if cov:
            dst_dir = os.path.join(phase_dir, "cover", s_slug, se_slug)
            os.makedirs(dst_dir, exist_ok=True)
            ext = os.path.splitext(cov)[1].lower()
            shutil.copy2(cov, os.path.join(dst_dir, ep_slug + ext))
            cov_rel = f"cover/{s_slug}/{se_slug}/{ep_slug}{ext}"

        # 字幕
        sub_rel = ""
        sub = sub_idx.get((norm(series), norm(season)), {}).get(norm(title))
        if sub:
            dst_dir = os.path.join(phase_dir, "subtitle", s_slug, se_slug)
            os.makedirs(dst_dir, exist_ok=True)
            ext = os.path.splitext(sub)[1].lower()
            shutil.copy2(sub, os.path.join(dst_dir, ep_slug + ext))
            sub_rel = f"subtitle/{s_slug}/{se_slug}/{ep_slug}{ext}"

        content_rows.append({
            "series": series,
            "season": season,
            "episode": title,
            "series_slug": s_slug,
            "season_slug": se_slug,
            "episode_slug": ep_slug,
            "video_id": "",
            "content_id": "",
            "size_mb": "",
            "hls": f"hls/{s_slug}/{se_slug}/{ep_slug}/index.m3u8",
            "video": "",
        })

    if not content_rows:
        return False, "转码全部失败"

    # ---- CSV ----
    fields = ["series", "season", "episode", "series_slug", "season_slug",
              "episode_slug", "video_id", "content_id", "size_mb", "hls", "video"]
    with open(os.path.join(phase_dir, "content.csv"), "w",
              encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for r in content_rows:
            w.writerow({k: r[k] for k in fields})

    with open(os.path.join(phase_dir, "words.csv"), "w",
              encoding="utf-8-sig", newline="") as f:
        csv.writer(f).writerow(
            ["word", "slug", "word_cn", "cambridge_level", "type",
             "core_flag", "times", "image", "audio"]
        )

    return True, f"{len(content_rows)} 集"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--official", default=r"E:\video-res\07_官方数据")
    ap.add_argument("--by-phase", default=r"E:\video-res\dist\by-phase")
    ap.add_argument("--out", default=r"E:\video-res\out\all-phases")
    ap.add_argument("--media", default=r"E:\video-res")
    ap.add_argument("--ffmpeg", default="ffmpeg")
    ap.add_argument("--phases", default="")
    ap.add_argument("--seg-seconds", type=int, default=4)
    ap.add_argument("--force", action="store_true", help="强制重转已有 HLS")
    ap.add_argument("--skip-transcode", action="store_true")
    ap.add_argument("--skip-pack", action="store_true")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    progress = os.path.join(args.out, "_progress.log")
    log(progress, "=" * 70)
    log(progress, "开始全量打包")

    rows = read_official(args.official)
    log(progress, f"官方排课去重后 {len(rows)} 条 (阶段/系列/季/集)")

    # ---- 建索引：一次性扫所有素材目录 ----
    by_level = {}
    for level, series, season, title in rows:
        by_level.setdefault(level, []).append((series, season, title))

    wanted = sorted(by_level)
    if args.phases:
        wanted = [int(p.strip().upper().replace("P", ""))
                  for p in args.phases.split(",") if p.strip()]

    log(progress, "扫描素材目录…")
    media_idx, cover_idx, sub_idx = {}, {}, {}
    roots = [os.path.join(args.media, "mp4"), os.path.join(args.media, "01_视频")]
    for level in wanted:
        for series, season, _ in by_level.get(level, []):
            key = (norm(series), norm(season))
            if key in media_idx:
                continue
            for root in roots:
                d = os.path.join(root, series, season)
                if os.path.isdir(d):
                    found = index_dir(d, VIDEO_EXTS)
                    if found:
                        media_idx.setdefault(key, {}).update(found)
            cover_idx[key] = index_dir(
                os.path.join(args.media, "04_封面", series, season), IMG_EXTS)
            sub_idx[key] = index_dir(
                os.path.join(args.media, "05_字幕", series, season), [".srt", ".vtt"])

    log(progress, f"索引完成：{len(media_idx)} 个系列季")

    if not shutil.which(args.ffmpeg) and not os.path.exists(args.ffmpeg):
        log(progress, f"[!] 找不到 ffmpeg: {args.ffmpeg}")

    # ---- 逐阶段 ----
    results = []
    for level in wanted:
        phase = f"P{level}"
        entries = by_level.get(level, [])
        t0 = time.time()

        ok, msg = build_phase(
            level, entries, args, progress,
            media_idx, cover_idx, sub_idx, args.ffmpeg,
        )
        log(progress, f"[{phase}] 阶段目录：{'完成' if ok else '失败'} — {msg}")

        if not ok or args.skip_pack:
            results.append((phase, ok, msg, ""))
            continue

        # 打包
        pack_dir = args.out
        cmd_pack = [
            sys.executable, os.path.join(SCRIPTS, "build_resource.py"),
            "--root", args.by_phase,
            "--out", pack_dir,
            "--phases", phase,
            "--official", args.official,
        ]
        r = subprocess.run(
            cmd_pack,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
        )
        pack_line = ""
        for line in (r.stdout or "").splitlines():
            if "[PACK]" in line or "排课" in line:
                pack_line = line.strip()
        if r.returncode != 0:
            log(progress, f"[{phase}] 打包失败：{(r.stderr or '')[-300:]}")
            results.append((phase, False, msg, "打包失败"))
            continue
        log(progress, f"[{phase}] {pack_line}")

        elapsed = time.time() - t0
        log(progress, f"[{phase}] 总耗时 {elapsed/60:.1f} 分钟")
        results.append((phase, True, msg, pack_line))

    # ---- 汇总 ----
    log(progress, "\n" + "=" * 70)
    log(progress, "汇总")
    log(progress, "=" * 70)
    ok_n = 0
    for phase, ok, msg, pack in results:
        flag = "OK  " if ok else "FAIL"
        if ok:
            ok_n += 1
        log(progress, f"  {flag} {phase:5} {msg:12} {pack}")
    log(progress, f"\n完成 {ok_n}/{len(results)} 个阶段")

    # ---- 校验 ----
    if not args.skip_pack and ok_n:
        log(progress, "\n校验中…")
        r = subprocess.run(
            [sys.executable, os.path.join(SCRIPTS, "verify_schedule.py"),
             "--official", args.official, "--packages", args.out],
            capture_output=True,
            encoding="utf-8",
            errors="replace",
        )
        out = (r.stdout or "")
        for line in out.splitlines():
            if any(k in line for k in ("PASS", "FAIL", "P1 ", "P2 ", "P1.", "P2.")):
                log(progress, "  " + line.strip())
        log(progress, f"校验退出码 {r.returncode}")

    log(progress, "全部结束")


if __name__ == "__main__":
    main()
