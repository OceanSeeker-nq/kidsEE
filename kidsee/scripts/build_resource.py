#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
把 by-phase/P1..P4 资源目录转换成可导入 kidsee 的 .kidsee 包 + manifest.json。

流程（与 resource_spec_draft.artifact.md 一致）：
  1. 读每个 P{n}/content.csv -> contents[].episodes[]
     - video 只用 hls（优先），mp4 丢弃
     - subtitle -> episodes[].subtitle + subtitleLang="bilingual"（你的 srt 是中英混排）
     - cover 按实际扩展名扫描（jpg/png 混杂）
  2. 读 words.csv -> words[]
     - image：CSV 里是 wordcard/image/<slug>（无扩展名），扫描实际扩展名补全
     - audio：原样
     - times -> atSec（取起始时间秒）
     - cambridge_level -> cambridge
     - type 2 -> kind=sentence
  3. 读 schedule.csv -> schedule[]（按列名取，正规 CSV）
     - 阶段(P1)->level，天->day，序号->seq，标题->episode，单个时长(分)->totalMin
     - 转换期用 (series,season,title) 校验能对上 content
  4. 生成每个 P{n}/manifest.json
  5. 打包 p{n}.kidsee（zip）：
     - 含 manifest.json + hls/ + subtitle/ + cover/ + wordcard/
     - 不含 media/(mp4)

用法：
  python build_resource.py --root E:\\video-res\\dist\\by-phase --out E:\\video-res\\out
  # 只转换不打包：    --no-pack
  # 只处理某阶段：    --phases P1,P2
"""
import argparse
import csv
import json
import os
import re
import sys
import zipfile

# Windows 控制台默认 GBK，打印中文/emoji 会 UnicodeEncodeError。
try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

# 系列 -> 语言（规范 §4）。未列出的默认 en。
SERIES_LANG = {
    "speak-english": "en",
    "super-simple-songs": "en",
}

# 图片扩展名优先级（规范 §3）
IMG_EXTS = [".png", ".webp", ".jpg", ".jpeg", ".gif"]

# 打包时排除的目录 / 后缀（规范 §7）
EXCLUDE_DIRS = {"media"}
EXCLUDE_EXTS = {".mp4", ".csv", ".json"}  # json 单独处理(manifest 要在根)

# 在线模式 baseUrl（由 --base-url 注入；空 = 离线包，不写 baseUrl）
BASE_URL = ""

# 只保留前 N 天的排课及其引用到的集（0 = 全部）。测试打包用。
MAX_DAYS = 0

# 官方数据根目录（含 02_排课数据/）。非空时用官方 24 阶段排课作为唯一真源。
OFFICIAL_DIR = ""


def parse_stage_level(phase: str):
    """'P4' -> 4"""
    m = re.match(r"^P(\d{1,2})$", phase.strip().upper())
    return int(m.group(1)) if m else None


def load_official_schedule(official_dir: str, level: int):
    """从官方《每日播放表.csv》取某阶段的排课（一比一，不重排不改写）。

    返回 list[dict]，元素形如：
        {level, day, seq, episode, series, season, contentId, videoId,
         sortInEpisode, coverUrl, coin, wordCount, interact, dayTotalMin, dayCount}
    """
    path = os.path.join(official_dir, "02_排课数据", "每日播放表.csv")
    if not os.path.exists(path):
        print(f"  ⚠ 找不到官方排课表：{path}")
        return []

    def _int(v, d=0):
        try:
            s = str(v).strip()
            return int(float(s)) if s else d
        except (TypeError, ValueError):
            return d

    out = []
    with open(path, "r", encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            if _int((row.get("阶段") or "").replace("P", "")) != level:
                continue
            title = (row.get("集名") or "").strip()
            day = _int(row.get("天"))
            if not title or day <= 0:
                continue
            item = {
                "level": level,
                "day": day,
                "seq": _int(row.get("序号"), 1),
                "episode": title,
                "series": (row.get("系列") or "").strip(),
                "season": (row.get("季") or "").strip(),
            }
            cid = (row.get("内容ID") or "").strip()
            if cid:
                item["officialContentId"] = cid
            vid = (row.get("视频ID") or "").strip()
            if vid:
                item["officialVideoId"] = vid
            sit = _int(row.get("集内排序"))
            if sit:
                item["sortInSeries"] = sit
            coin = _int(row.get("本条金币"))
            if coin:
                item["coin"] = coin
            wc = _int(row.get("本条词数"))
            if wc:
                item["wordCount"] = wc
            interact = (row.get("互动游戏") or "").strip()
            if interact:
                item["interact"] = interact
            lesson = (row.get("lesson_id") or "").strip()
            if lesson:
                item["lessonId"] = lesson
            dtotal = _int(row.get("当天总时长(分)"))
            if dtotal:
                item["dayTotalMin"] = dtotal
            dcount = _int(row.get("当天内容数"))
            if dcount:
                item["dayCount"] = dcount
            out.append(item)
    return out


def time_to_sec(t: str) -> int:
    """'00:00:35,260' -> 35（秒，向下取整）。也兼容 '00:00:35.260'"""
    t = t.strip().replace(",", ".")
    m = re.match(r"^(\d{1,2}):(\d{2}):(\d{2})(\.\d+)?$", t)
    if not m:
        return 0
    h, mm, ss = int(m.group(1)), int(m.group(2)), int(m.group(3))
    return h * 3600 + mm * 60 + ss


def parse_times_start(times: str) -> int:
    """words.csv 的 times='00:00:35,260 --> 00:00:37,260' 取左边起始秒。"""
    if not times:
        return 0
    left = times.split("-->")[0].strip()
    return time_to_sec(left)


def scan_image(wordcard_dir: str, slug_or_rel: str) -> str:
    """
    给定 CSV 里的 image 值（如 'wordcard/image/are-you-ready'），
    按 IMG_EXTS 优先级找实际存在的文件，返回相对路径（含扩展名）。
    找不到返回 ''。
    """
    rel = slug_or_rel.strip().replace("\\", "/")
    base = os.path.basename(rel)
    img_dir = os.path.join(wordcard_dir, "image")
    if not os.path.isdir(img_dir):
        return ""
    # 精确 basename 大小写不敏感匹配
    files = {}
    for fn in os.listdir(img_dir):
        name, ext = os.path.splitext(fn)
        files[name.lower()] = (fn, ext.lower())
    hit = files.get(base.lower())
    if hit:
        fn, _ext = hit
        return f"wordcard/image/{fn}"
    # 回退：遍历 IMG_EXTS 拼
    for ext in IMG_EXTS:
        cand = os.path.join(img_dir, base + ext)
        if os.path.exists(cand):
            return f"wordcard/image/{base}{ext}"
    return ""


def scan_cover(cover_dir: str, series_slug: str, season_slug: str, episode_slug: str) -> str:
    """封面按实际扩展名扫描。返回相对路径或 ''。"""
    rel_dir = os.path.join(cover_dir, series_slug, season_slug)
    for ext in IMG_EXTS:
        cand = os.path.join(rel_dir, episode_slug + ext)
        if os.path.exists(cand):
            return f"cover/{series_slug}/{season_slug}/{episode_slug}{ext}"
    return ""


def m3u8_duration_seconds(phase_dir: str, hls_rel: str) -> int:
    """读 m3u8 汇总所有 #EXTINF 的秒数，四舍五入为整数秒。

    hls_rel 是相对路径（如 hls/.../index.m3u8），相对 phase_dir。
    读不到或没有 EXTINF 返回 0。
    如果是 master playlist（含 EXT-X-STREAM-INF），取第一个子 playlist 再算。
    """
    def _sum_extinf(path):
        if not os.path.exists(path):
            return 0
        total = 0.0
        sub = None
        try:
            with open(path, "r", encoding="utf-8", errors="replace") as f:
                for line in f:
                    line = line.strip()
                    if line.startswith("#EXTINF:"):
                        val = line[len("#EXTINF:"):].split(",")[0].strip()
                        try:
                            total += float(val)
                        except ValueError:
                            pass
                    elif line.startswith("#EXT-X-STREAM-INF") and sub is None:
                        # master：下一条非注释行是子 playlist
                        for nxt in f:
                            nxt = nxt.strip()
                            if nxt and not nxt.startswith("#"):
                                sub = nxt
                                break
        except Exception:
            return 0
        return total, sub

    full = os.path.join(phase_dir, hls_rel.replace("/", os.sep))
    res = _sum_extinf(full)
    if isinstance(res, tuple):
        total, sub = res
        if total <= 0 and sub:
            # 解析子 playlist
            sub_path = os.path.join(os.path.dirname(full), sub.replace("/", os.sep))
            r2 = _sum_extinf(sub_path)
            if isinstance(r2, tuple):
                total = r2[0]
        return int(round(total)) if total > 0 else 0
    return 0


def read_csv(path: str):
    with open(path, "r", encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def read_csv_rows(path: str):
    """返回 (header, rows) 均为 list，用于按位置而非列名取值。"""
    with open(path, "r", encoding="utf-8-sig", newline="") as f:
        r = csv.reader(f)
        rows = list(r)
    if not rows:
        return [], []
    return rows[0], rows[1:]


def _build_schedule_from_csv(sched_header, sched_raw, contents, ep_triple,
                             schedule, ep_duration, level):
    """传统模式：从 <phase>/schedule.csv 读排课（已被官方模式取代，保留兼容）。

    返回 (miss_count, miss_samples)。
    """
    miss = 0
    samples = []

    def col(row, name_candidates, fallback_idx):
        for i, h in enumerate(sched_header):
            if h.strip() in name_candidates:
                return row[i] if i < len(row) else ""
        return row[fallback_idx] if fallback_idx < len(row) else ""

    for row in sched_raw:
        if not row or len(row) < 8:
            continue
        day = int(col(row, {"天"}, 1).strip() or 0)
        seq = int(col(row, {"序号"}, 2).strip() or 1)
        title = col(row, {"标题", "集名"}, 3).strip()
        series = col(row, {"系列"}, 4).strip()
        season = col(row, {"季"}, 5).strip()
        # 官方 schedule.csv 第 9 列叫「当天总时长(分)」，是**当天合计**，
        # 同一天的三行会重复同一个数。绝不能当成单集时长写进 totalMin。
        day_total_min = int(
            (col(row, {"当天总时长(分)", "单个时长(分)"}, 8).strip() or 0)
        )
        if not title or day <= 0:
            continue
        if MAX_DAYS and day > MAX_DAYS:
            continue
        triple = (series, season, title)
        if triple not in ep_triple:
            miss += 1
            if len(samples) < 5:
                samples.append(f"{series}|{season}|{title}")
            continue
        target_cid = None
        for c in contents:
            if c["title"] == series and c["subtitle"] == season:
                target_cid = c["id"]
                break
        item = {
            "level": level,
            "day": day,
            "seq": seq,
            "episode": title,
            "series": series,
            "season": season,
        }
        if target_cid:
            item["content"] = target_cid
        dur_sec = ep_duration.get(triple)
        if dur_sec:
            item["durationSec"] = dur_sec
            item["totalMin"] = round(dur_sec / 60.0, 2)
        if day_total_min > 0:
            item["dayTotalMin"] = day_total_min
        schedule.append(item)

    return miss, samples


def build_phase_manifest(phase_dir: str, phase: str):
    """返回 (manifest dict, warnings list)。"""
    level = parse_stage_level(phase)
    warnings = []
    base = phase_dir

    content_rows = read_csv(os.path.join(base, "content.csv"))
    words_rows = read_csv(os.path.join(base, "words.csv")) if os.path.exists(
        os.path.join(base, "words.csv")) else []
    sched_path = os.path.join(base, "schedule.csv")
    sched_header, sched_raw = read_csv_rows(sched_path) if os.path.exists(sched_path) else ([], [])

    # ---- 分组 content：(series_slug, season_slug) -> content ----
    contents = []          # 保持顺序
    content_index = {}     # key -> content obj
    ep_triple = {}         # (series, season, title) -> True  (供 schedule 校验)

    sub_dir = os.path.join(base, "subtitle")
    cover_dir = os.path.join(base, "cover")
    media_missing = 0

    for row in content_rows:
        series = (row.get("series") or "").strip()
        season = (row.get("season") or "").strip()
        series_slug = (row.get("series_slug") or "").strip()
        season_slug = (row.get("season_slug") or "").strip()
        episode = (row.get("episode") or "").strip()
        episode_slug = (row.get("episode_slug") or "").strip()
        hls = (row.get("hls") or "").strip()
        video = (row.get("video") or "").strip()

        if not episode:
            continue

        key = (series_slug, season_slug)
        if key not in content_index:
            lang = SERIES_LANG.get(series_slug, "en")
            cid = f"{series_slug}__{season_slug}"
            c = {
                "id": cid,
                "title": series or series_slug,
                "subtitle": season,
                "type": "video",
                "language": lang,
                "level": level,
                "category": series or series_slug,
                "cover": "",
                "episodes": [],
            }
            content_index[key] = c
            contents.append(c)
        c = content_index[key]

        # video 只用 hls；没有 hls 才回退 video（但规范要求丢 mp4，这里记录）
        if hls:
            media = hls
        elif video:
            media = video
            warnings.append(f"{phase} {episode}: 无 hls，回退 mp4（不规范）")
        else:
            media = ""
            media_missing += 1
            warnings.append(f"{phase} {episode}: 无任何媒体地址")

        # 字幕
        sub_rel = ""
        srt_cand = os.path.join(sub_dir, series_slug, season_slug, episode_slug + ".srt")
        vtt_cand = os.path.join(sub_dir, series_slug, season_slug, episode_slug + ".vtt")
        if os.path.exists(srt_cand):
            sub_rel = f"subtitle/{series_slug}/{season_slug}/{episode_slug}.srt"
        elif os.path.exists(vtt_cand):
            sub_rel = f"subtitle/{series_slug}/{season_slug}/{episode_slug}.vtt"

        ep = {
            "title": episode,
            "video": media,
        }
        # 时长：由 m3u8 的 #EXTINF 汇总（没有则 0，导入器/计划会受影响）。
        dur = 0
        if media.endswith(".m3u8"):
            dur = m3u8_duration_seconds(base, media)
        if dur > 0:
            ep["durationSec"] = dur
        if sub_rel:
            ep["subtitle"] = sub_rel
            ep["subtitleLang"] = "bilingual"  # 你的 srt 是中英混排
        cov = scan_cover(cover_dir, series_slug, season_slug, episode_slug)
        if cov:
            ep["cover"] = cov
        c["episodes"].append(ep)
        ep_triple[(series, season, episode)] = True

    # content 封面：取第一集封面兜底
    for c in contents:
        if not c["cover"] and c["episodes"]:
            c["cover"] = c["episodes"][0].get("cover", "")

    # ---- words ----
    wordcard_dir = os.path.join(base, "wordcard")
    words = []
    img_missing = 0
    for w in words_rows:
        text = (w.get("word") or "").strip()
        if not text:
            continue
        kind = "sentence" if (w.get("type") or "1").strip() == "2" else "word"
        img = scan_image(wordcard_dir, w.get("image") or "")
        if not img:
            img_missing += 1
        item = {
            "text": text,
            "meaning": (w.get("word_cn") or "").strip(),
            "kind": kind,
        }
        cb = (w.get("cambridge_level") or "").strip()
        if cb:
            item["cambridge"] = cb
        if img:
            item["image"] = img
        aud = (w.get("audio") or "").strip()
        if aud:
            item["audio"] = aud.replace("\\", "/")
        at = parse_times_start(w.get("times") or "")
        if at > 0:
            item["atSec"] = at
        words.append(item)

    # ---- schedule ----
    # schedule.csv 列顺序（与表头可能不一致，按位置读）：
    # 0阶段 1天 2序号 3标题 4系列 5季 6内容ID 7视频ID 8单个时长(分) 9资源路径
    # 为健壮，先按表头名定位索引；取不到再用位置兼容。
    schedule = []
    sched_miss = 0
    sched_miss_samples = []

    # 单集时长（秒）：由 m3u8 #EXTINF 汇总，(series, season, title) -> sec
    ep_duration = {}
    for c in contents:
        for e in c["episodes"]:
            if e.get("durationSec"):
                ep_duration[(c["title"], c["subtitle"], e["title"])] = e["durationSec"]

    if OFFICIAL_DIR:
        # ---------- 官方模式：排课真源 = 官方《每日播放表》 ----------
        raw_sched = load_official_schedule(OFFICIAL_DIR, level)
        if not raw_sched:
            warnings.append(f"{phase}: 官方排课为空（level={level}）")
        for it in raw_sched:
            if MAX_DAYS and it["day"] > MAX_DAYS:
                continue
            triple = (it["series"], it["season"], it["episode"])
            if triple not in ep_triple:
                sched_miss += 1
                if len(sched_miss_samples) < 5:
                    sched_miss_samples.append(
                        f"{it['series']}|{it['season']}|{it['episode']}"
                    )
                continue
            target_cid = None
            for c in contents:
                if c["title"] == it["series"] and c["subtitle"] == it["season"]:
                    target_cid = c["id"]
                    break
            if target_cid:
                it["content"] = target_cid
            dur_sec = ep_duration.get(triple)
            if dur_sec:
                it["durationSec"] = dur_sec
                # totalMin = 单集时长（分钟）；dayTotalMin = 当天合计（官方值）。
                it["totalMin"] = round(dur_sec / 60.0, 2)
            schedule.append(it)
        # 官方排课按 (day, seq) 排好，保证导入顺序稳定
        schedule.sort(key=lambda x: (x["day"], x["seq"]))
    else:
        # ---------- 传统模式：读 <phase>/schedule.csv ----------
        sched_miss, sched_miss_samples = _build_schedule_from_csv(
            sched_header, sched_raw, contents, ep_triple,
            schedule, ep_duration, level,
        )

    # 只保留前 MAX_DAYS 天：把 contents 里的集裁剪到排课引用到的那些，
    # 并收集要打包的媒体路径前缀，供 pack_kidsee 过滤。
    keep_media = None  # None = 全部
    if MAX_DAYS:
        ref_titles = {it["episode"] for it in schedule}
        keep_media = set()
        for c in contents:
            kept = [e for e in c["episodes"] if e["title"] in ref_titles]
            c["episodes"] = kept
            for e in kept:
                # 记录这一集的 hls 目录 / 字幕 / 封面 前缀
                v = e.get("video", "")
                if v.endswith(".m3u8"):
                    keep_media.add(v.rsplit("/", 1)[0] + "/")  # hls 目录
                if e.get("subtitle"):
                    keep_media.add(e["subtitle"])
                if e.get("cover"):
                    keep_media.add(e["cover"])
        # 丢掉裁剪后变空的内容
        contents = [c for c in contents if c["episodes"]]
        # 内容封面也跟着重算
        for c in contents:
            if c["episodes"]:
                c["cover"] = c["episodes"][0].get("cover", "")

    manifest = {
        "version": 1,
        "name": f"{phase} 资源",
        "contents": contents,
        "words": words,
        "schedule": schedule,
    }
    # 在线模式：调用方给了 base_url 就写进顶层（离线包不写）。
    if BASE_URL:
        manifest["baseUrl"] = f"{BASE_URL.rstrip('/')}/{phase}/"
    # 保证 key 顺序好读：version,name,baseUrl(若有),contents...
    ordered = {"version": manifest["version"], "name": manifest["name"]}
    if "baseUrl" in manifest:
        ordered["baseUrl"] = manifest["baseUrl"]
    ordered["contents"] = contents
    ordered["words"] = words
    ordered["schedule"] = schedule
    manifest = ordered

    stats = {
        "contents": len(contents),
        "episodes": sum(len(c["episodes"]) for c in contents),
        "words": len(words),
        "schedule": len(schedule),
        "warn_media_missing": media_missing,
        "warn_img_missing": img_missing,
        "warn_sched_miss": sched_miss,
        "sched_miss_samples": sched_miss_samples,
        "keep_media": keep_media,
    }
    return manifest, warnings, stats


def write_manifest(manifest, path):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)


def _want(rel, keep_media):
    """keep_media 为 None 时全要；否则只保留命中前缀的。"""
    if keep_media is None:
        return True
    # wordcard/ 全部保留（体积小，且计划/词库都可能用）
    if rel.startswith("wordcard/"):
        return True
    for pref in keep_media:
        if rel == pref or rel.startswith(pref):
            return True
    return False


def pack_kidsee(phase_dir: str, manifest_path: str, out_path: str, keep_media=None):
    """把素材 + manifest 打成一个 zip（.kidsee），排除 mp4/媒体目录/csv/统计json。

    keep_media 不为 None 时，只打包命中它前缀的 hls/字幕/封面（测试用裁剪）。
    """
    total = 0
    with zipfile.ZipFile(out_path, "w", zipfile.ZIP_STORED) as z:
        # manifest 放根
        z.write(manifest_path, "manifest.json")
        total += 1
        for root, dirs, files in os.walk(phase_dir):
            # 排除顶层 media 目录
            rel_root = os.path.relpath(root, phase_dir)
            top = rel_root.split(os.sep)[0] if rel_root != "." else ""
            if top in EXCLUDE_DIRS:
                continue
            for fn in files:
                ext = os.path.splitext(fn)[1].lower()
                if ext in EXCLUDE_EXTS:
                    continue
                abspath = os.path.join(root, fn)
                # 跳过根下统计用 manifest.json（已单独加入）
                rel = os.path.relpath(abspath, phase_dir).replace("\\", "/")
                if not _want(rel, keep_media):
                    continue
                z.write(abspath, rel)
                total += 1
    return total, os.path.getsize(out_path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True, help="by-phase 根目录")
    ap.add_argument("--out", required=True, help="输出目录")
    ap.add_argument("--phases", default="P1,P2,P3,P4")
    ap.add_argument("--no-pack", action="store_true", help="只转换 manifest 不打包")
    ap.add_argument("--base-url", default="",
                    help="在线模式：给 manifest 写 baseUrl（如 https://nas.local/kidsee）。不填=离线包")
    ap.add_argument("--max-days", type=int, default=0,
                    help="只保留前 N 天的排课及引用到的集（0=全部）。测试打包用")
    ap.add_argument("--official", default="",
                    help="官方数据根目录（含 02_排课数据/）。给了就用官方 24 阶段排课，"
                         "否则读 <root>/<phase>/schedule.csv")
    args = ap.parse_args()

    global BASE_URL, MAX_DAYS, OFFICIAL_DIR
    BASE_URL = (args.base_url or "").strip()
    MAX_DAYS = args.max_days or 0
    OFFICIAL_DIR = (args.official or "").strip()
    if OFFICIAL_DIR:
        print(f"[官方模式] 排课真源：{OFFICIAL_DIR}")

    phases = [p.strip() for p in args.phases.split(",") if p.strip()]
    os.makedirs(args.out, exist_ok=True)

    for phase in phases:
        phase_dir = os.path.join(args.root, phase)
        if not os.path.isdir(phase_dir):
            print(f"[跳过] 不存在：{phase_dir}")
            continue
        print(f"=== 处理 {phase} ===")
        manifest, warnings, stats = build_phase_manifest(phase_dir, phase)
        manifest_path = os.path.join(args.out, f"{phase}.manifest.json")
        write_manifest(manifest, manifest_path)
        print(f"  manifest: {manifest_path}")
        print(f"  内容 {stats['contents']} / 集 {stats['episodes']} / 词 {stats['words']} / 排课 {stats['schedule']}")
        if stats["warn_media_missing"]:
            print(f"  ⚠ 缺媒体 {stats['warn_media_missing']} 集")
        if stats["warn_img_missing"]:
            print(f"  ⚠ 缺词卡图 {stats['warn_img_missing']} 个")
        if stats["warn_sched_miss"]:
            print(f"  ⚠ 排课匹配失败 {stats['warn_sched_miss']} 条，例：{stats['sched_miss_samples']}")

        if not args.no_pack:
            kidsee_path = os.path.join(args.out, f"{phase}.kidsee")
            n, size = pack_kidsee(phase_dir, manifest_path, kidsee_path, keep_media=stats.get("keep_media"))
            print(f"  [PACK] {kidsee_path}  files={n} / {size/1024/1024:.1f} MB")

    print("完成。")


if __name__ == "__main__":
    main()
