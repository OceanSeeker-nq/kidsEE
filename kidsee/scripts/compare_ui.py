#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
原版 vs 我们的 App —— 全自动 UI 对比。

用法：
    python compare_ui.py              # 完整对比（截图 + UI 树 + 像素 diff）
    python compare_ui.py --no-pixel   # 跳过像素 diff（更快）
    python compare_ui.py --keep       # 保留中间产物

流程：
    1. force-stop 两个 App
    2. 启动原版 → 等加载 → 截图 + uiautomator dump → force-stop
    3. 启动我们的 → 等加载 → 截图 + uiautomator dump → force-stop
    4. 逐元素对比（文案 / 坐标 / 尺寸 / 间距）
    5. 像素级 diff（Pillow）
    6. 输出报告（Markdown + 差异热力图）

为什么必须串行：两个 App 用同一套 sqflite，同时跑会 SQLITE_BUSY。
"""
import argparse
import json
import os
import re
import subprocess
import sys
import time
from datetime import datetime

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ADB = r"D:\Android\Sdk\platform-tools\adb.exe"

ORIGINAL_PKG = "com.ukids.client.phone"
OURS_PKG = "com.kidsee.app"

# 原版入口：**直接启动儿童模式主页**。
#
# 不能走 launcher（PrivacyActivity → 家长端），因为：
#   1. launcher 路径会先进家长端 parentCenter.AppModelLandActivity
#   2. 从那里切儿童模式需要手动点（PIN/乘法验证）
# 直接 start NewChildHomeActivity 能一步到位（实测可行）。
ORIGINAL_ACTIVITY = (
    "com.ukids.client.phone/.activity.home.NewChildHomeActivity"
)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "_compare")


# ---------------------------------------------------------------- adb

def adb(*args, timeout=60, check=False):
    """跑一条 adb 命令，返回 stdout 文本。"""
    cmd = [ADB] + list(args)
    try:
        r = subprocess.run(
            cmd, capture_output=True, timeout=timeout, text=False
        )
    except subprocess.TimeoutExpired:
        print(f"  [timeout] adb {' '.join(args)}")
        return ""
    out = r.stdout.decode("utf-8", errors="replace")
    if check and r.returncode != 0:
        err = r.stderr.decode("utf-8", errors="replace")
        raise RuntimeError(f"adb {' '.join(args)} failed: {err[:200]}")
    return out


def shell(*args, **kw):
    return adb("shell", *args, **kw)


def screen_size():
    """返回 (w, h) 像素。"""
    out = shell("wm", "size")
    m = re.search(r"(\d+)x(\d+)", out)
    if not m:
        return (0, 0)
    return (int(m.group(1)), int(m.group(2)))


def screen_density():
    """返回 dpi（如 560）。"""
    out = shell("wm", "density")
    m = re.search(r"(\d+)", out.replace("Override ", "").split("\n")[-1])
    if m:
        return int(m.group(1))
    m = re.search(r"(\d+)", out)
    return int(m.group(1)) if m else 160


def screenshot(path):
    """截图到本地 path。用 screencap 落盘再 pull，避免 PowerShell 破坏二进制。"""
    shell("screencap", "-p", "/sdcard/_cmp.png")
    adb("pull", "/sdcard/_cmp.png", path)
    shell("rm", "-f", "/sdcard/_cmp.png")
    return os.path.exists(path)


def dump_ui(path):
    """dump UI 树到本地 path。返回 XML 文本。"""
    shell("uiautomator", "dump", "/sdcard/_cmp.xml")
    adb("pull", "/sdcard/_cmp.xml", path)
    shell("rm", "-f", "/sdcard/_cmp.xml")
    if not os.path.exists(path):
        return ""
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


# ---------------------------------------------------------------- 元素提取

BOUNDS_RE = re.compile(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]")


def parse_nodes(xml_text):
    """把 uiautomator XML 解析成 dict 列表。"""
    if not xml_text:
        return []
    # 用正则而不是 XML 解析器：uiautomator 的 XML 有时不合法
    nodes = []
    for m in re.finditer(r"<node\b([^>]*)>", xml_text):
        attrs = m.group(1)
        node = {}
        for a in re.finditer(r'(\w[\w-]*)="([^"]*)"', attrs):
            node[a.group(1)] = a.group(2)
        b = BOUNDS_RE.search(node.get("bounds", ""))
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            node["_box"] = (x1, y1, x2, y2)
        nodes.append(node)
    return nodes


def visible(nodes):
    """只保留有文案或有 id 的节点。"""
    out = []
    for n in nodes:
        t = (n.get("text") or "").strip()
        d = (n.get("content-desc") or "").strip()
        rid = (n.get("resource-id") or "").strip()
        if t or d or rid:
            out.append(n)
    return out


def label_of(node):
    """给节点一个可读标签。"""
    t = (node.get("text") or "").strip()
    d = (node.get("content-desc") or "").strip()
    rid = (node.get("resource-id") or "").replace(
        ORIGINAL_PKG + ":id/", ""
    ).replace(OURS_PKG + ":id/", "")
    if t:
        return t
    if d:
        return d
    return rid


def box_dp(box, dpi):
    """px -> dp。"""
    k = dpi / 160.0
    return tuple(round(v / k, 1) for v in box)


# ---------------------------------------------------------------- 单端采集

def resolve_launcher(pkg):
    """用 `cmd package resolve-activity` 拿到入口 Activity。"""
    out = shell("cmd", "package", "resolve-activity", "--brief", pkg)
    for line in reversed(out.strip().split("\n")):
        line = line.strip()
        if "/" in line and line.startswith(pkg):
            return line
    return None


def foreground_pkg():
    """当前前台应用的包名。"""
    out = shell("dumpsys", "activity", "activities")
    m = re.search(r"ResumedActivity.*?(\S+)/(\S+)\s", out)
    if m:
        return m.group(1), m.group(2)
    m = re.search(r"topResumedActivity.*?(\S+)/(\S+)\s", out)
    if m:
        return m.group(1), m.group(2)
    return ("", "")


def capture(app_name, pkg, activity, tag, wait_sec):
    """启动 App → 等待 → 截图 + dump → 停掉。"""
    print(f"\n=== 采集 {app_name} ===")
    shell("am", "force-stop", pkg)
    time.sleep(1.5)

    # 动态取入口 Activity（原版从 launcher 进是 PrivacyActivity，
    # 不是 NewChildHomeActivity，写死会启动失败）
    target = activity or resolve_launcher(pkg)
    if not target:
        print(f"  ✗ 找不到 {pkg} 的入口 Activity")
        return {"app": app_name, "pkg": pkg, "activity": "",
                "screenshot": None, "xml_path": "", "nodes": []}
    print(f"  入口     : {target}")
    shell("am", "start", "-n", target)

    # 等启动：先等到前台确实是这个包
    deadline = time.time() + wait_sec
    started = False
    while time.time() < deadline:
        time.sleep(1.5)
        fg, _ = foreground_pkg()
        if fg == pkg:
            started = True
            break
    if not started:
        fg, _ = foreground_pkg()
        print(f"  ✗ 未进入 {pkg}（当前前台：{fg or '无'}）")

    # 再等界面稳定（连续两次 UI dump 一致）
    prev = ""
    stable = 0
    while time.time() < deadline:
        time.sleep(2)
        cur = dump_ui(os.path.join(OUT, f"_tmp_{tag}.xml"))
        if cur and cur == prev:
            stable += 1
            if stable >= 1:
                break
        else:
            stable = 0
        prev = cur

    shot = os.path.join(OUT, f"{tag}.png")
    ok = screenshot(shot)
    xml_path = os.path.join(OUT, f"{tag}.xml")
    xml = dump_ui(xml_path)

    fg, act = foreground_pkg()
    cur_act = f"{fg}/{act}" if fg else ""

    # 采集完立即停掉，避免两个 App 抢 sqflite
    shell("am", "force-stop", pkg)

    nodes = visible(parse_nodes(xml))
    print(f"  前台     : {cur_act}")
    print(f"  截图     : {'OK' if ok else 'FAIL'}")
    print(f"  元素数   : {len(nodes)}")
    if fg != pkg:
        print(f"  ⚠ 截图可能不属于 {pkg}！")

    return {
        "app": app_name,
        "pkg": pkg,
        "activity": cur_act,
        "screenshot": shot if ok else None,
        "xml_path": xml_path,
        "nodes": nodes,
        "ok": (fg == pkg),
    }


# ---------------------------------------------------------------- 对比

def compare_nodes(orig, ours, dpi):
    """按「标签」匹配两边的元素，比较坐标与尺寸。"""
    def index(nodes):
        d = {}
        for n in nodes:
            key = label_of(n)
            if not key or "_box" not in n:
                continue
            # 同名元素取第一个
            d.setdefault(key, n)
        return d

    oi = index(orig["nodes"])
    ui = index(ours["nodes"])

    rows = []
    all_keys = sorted(set(oi) | set(ui))
    for k in all_keys:
        o = oi.get(k)
        u = ui.get(k)
        if o and u:
            ob = box_dp(o["_box"], dpi)
            ub = box_dp(u["_box"], dpi)
            dx = round(ub[0] - ob[0], 1)
            dy = round(ub[1] - ob[1], 1)
            ow = round(ob[2] - ob[0], 1)
            oh = round(ob[3] - ob[1], 1)
            uw = round(ub[2] - ub[0], 1)
            uh = round(ub[3] - ub[1], 1)
            dw = round(uw - ow, 1)
            dh = round(uh - oh, 1)
            ok = abs(dx) <= 2 and abs(dy) <= 2 and abs(dw) <= 2 and abs(dh) <= 2
            rows.append({
                "key": k,
                "status": "OK" if ok else "DIFF",
                "orig": (ob[0], ob[1], ow, oh),
                "ours": (ub[0], ub[1], uw, uh),
                "delta": (dx, dy, dw, dh),
            })
        elif o and not u:
            rows.append({
                "key": k,
                "status": "MISSING_IN_OURS",
                "orig": (box_dp(o["_box"], dpi)[0],
                         box_dp(o["_box"], dpi)[1],
                         round(box_dp(o["_box"], dpi)[2] - box_dp(o["_box"], dpi)[0], 1),
                         round(box_dp(o["_box"], dpi)[3] - box_dp(o["_box"], dpi)[1], 1)),
                "ours": None,
                "delta": None,
            })
        else:
            rows.append({
                "key": k,
                "status": "EXTRA_IN_OURS",
                "orig": None,
                "ours": (box_dp(u["_box"], dpi)[0],
                         box_dp(u["_box"], dpi)[1],
                         round(box_dp(u["_box"], dpi)[2] - box_dp(u["_box"], dpi)[0], 1),
                         round(box_dp(u["_box"], dpi)[3] - box_dp(u["_box"], dpi)[1], 1)),
                "delta": None,
            })
    return rows


def pixel_diff(a_path, b_path, out_path):
    """两张图做像素 diff，输出热力图 + 统计。"""
    try:
        from PIL import Image, ImageChops
    except ImportError:
        return {"error": "Pillow 未安装"}
    if not (a_path and b_path and os.path.exists(a_path) and os.path.exists(b_path)):
        return {"error": "截图缺失"}

    a = Image.open(a_path).convert("RGB")
    b = Image.open(b_path).convert("RGB")
    if a.size != b.size:
        b = b.resize(a.size)

    diff = ImageChops.difference(a, b)
    bbox = diff.getbbox()
    hist = diff.convert("L").histogram()
    total = sum(hist)
    # 差异阈值：灰度 > 12 算「明显不同」
    changed = sum(hist[13:])
    ratio = changed / total if total else 0

    # 热力图：原图 + 红色高亮差异区
    from PIL import ImageEnhance
    heat = a.copy()
    mask = diff.convert("L").point(lambda p: 255 if p > 12 else 0)
    red = Image.new("RGB", a.size, (255, 0, 0))
    heat.paste(red, (0, 0), mask)
    ImageEnhance.Contrast(heat).enhance(0.6).save(out_path)

    return {
        "ratio": round(ratio * 100, 2),
        "changed_px": changed,
        "total_px": total,
        "bbox": bbox,
        "heatmap": out_path,
    }


# ---------------------------------------------------------------- 报告

def write_report(cap_o, cap_u, rows, pix, dpi, size):
    path = os.path.join(OUT, "对比报告.md")
    ok = [r for r in rows if r["status"] == "OK"]
    diff = [r for r in rows if r["status"] == "DIFF"]
    miss = [r for r in rows if r["status"] == "MISSING_IN_OURS"]
    extra = [r for r in rows if r["status"] == "EXTRA_IN_OURS"]

    L = []
    L.append("# 原版 vs 我们的 App · UI 对比报告\n")
    L.append(f"> 生成时间：{datetime.now():%Y-%m-%d %H:%M:%S}")
    L.append(f"> 设备：{size[0]}×{size[1]}px @ {dpi}dpi"
             f"（1dp = {dpi/160:.3f}px）\n")

    L.append("## 一、概览\n")
    L.append("| 项目 | 原版 | 我们 |")
    L.append("|---|---|---|")
    L.append(f"| 包名 | `{cap_o['pkg']}` | `{cap_u['pkg']}` |")
    L.append(f"| Activity | `{cap_o['activity']}` | `{cap_u['activity']}` |")
    L.append(f"| 元素数 | {len(cap_o['nodes'])} | {len(cap_u['nodes'])} |")
    L.append("")

    if not cap_o.get("ok", True) or not cap_u.get("ok", True):
        L.append("## ⚠️ 采集异常\n")
        if not cap_o.get("ok", True):
            L.append(f"- 原版未能启动到前台（前台：`{cap_o['activity']}`）")
        if not cap_u.get("ok", True):
            L.append(f"- 我们的未能启动到前台（前台：`{cap_u['activity']}`）")
        L.append("\n**下面的对比结果不可信**，请先看截图确认。\n")

    L.append("## 二、元素对比\n")
    L.append(f"| 结果 | 数量 |")
    L.append("|---|---|")
    L.append(f"| ✅ 一致（±2dp） | **{len(ok)}** |")
    L.append(f"| ⚠️ 有偏差 | **{len(diff)}** |")
    L.append(f"| ❌ 我们缺失 | **{len(miss)}** |")
    L.append(f"| ➕ 我们多出 | **{len(extra)}** |")
    L.append("")

    if diff:
        L.append("### 2.1 尺寸/位置有偏差\n")
        L.append("| 元素 | 原版 x,y,w,h | 我们 x,y,w,h | Δx Δy Δw Δh |")
        L.append("|---|---|---|---|")
        for r in sorted(diff, key=lambda x: -(
                abs(x["delta"][0]) + abs(x["delta"][1]) +
                abs(x["delta"][2]) + abs(x["delta"][3]))):
            o = r["orig"]
            u = r["ours"]
            d = r["delta"]
            L.append(
                f"| {r['key'][:28]} | {o[0]},{o[1]},{o[2]},{o[3]} "
                f"| {u[0]},{u[1]},{u[2]},{u[3]} "
                f"| {d[0]:+} {d[1]:+} {d[2]:+} {d[3]:+} |"
            )
        L.append("")

    if miss:
        L.append("### 2.2 我们有缺失的元素\n")
        L.append("| 元素 | 原版位置 |")
        L.append("|---|---|")
        for r in miss:
            o = r["orig"]
            L.append(f"| {r['key'][:40]} | {o[0]},{o[1]}, {o[2]}×{o[3]} |")
        L.append("")

    if extra:
        L.append("### 2.3 我们多出的元素\n")
        L.append("| 元素 | 我们的位置 |")
        L.append("|---|---|")
        for r in extra:
            u = r["ours"]
            L.append(f"| {r['key'][:40]} | {u[0]},{u[1]}, {u[2]}×{u[3]} |")
        L.append("")

    L.append("## 三、像素级对比\n")
    if pix.get("error"):
        L.append(f"⚠️ {pix['error']}\n")
    else:
        L.append(f"| 指标 | 值 |")
        L.append("|---|---|")
        L.append(f"| 差异像素占比 | **{pix['ratio']}%** |")
        L.append(f"| 变化像素数 | {pix['changed_px']:,} / {pix['total_px']:,} |")
        L.append(f"| 差异包围盒 | {pix['bbox']} |")
        L.append("")
        L.append(f"热力图：`{os.path.basename(pix['heatmap'])}`"
                 f"（红色 = 差异区域）\n")

    L.append("## 四、截图\n")
    L.append(f"| | 文件 |")
    L.append("|---|---|")
    L.append(f"| 原版 | `{os.path.basename(cap_o['screenshot'] or 'N/A')}` |")
    L.append(f"| 我们 | `{os.path.basename(cap_u['screenshot'] or 'N/A')}` |")
    L.append("")

    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(L))
    return path


# ---------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-pixel", action="store_true", help="跳过像素 diff")
    ap.add_argument("--wait-orig", type=int, default=30, help="原版等待秒数")
    ap.add_argument("--wait-ours", type=int, default=25, help="我们等待秒数")
    args = ap.parse_args()

    os.makedirs(OUT, exist_ok=True)

    print("=" * 60)
    print("原版 vs 我们的 App · 全自动 UI 对比")
    print("=" * 60)

    dev = adb("devices")
    if "device" not in dev.replace("List of devices", ""):
        print("✗ 没有连接的设备")
        return 1

    # 把可能抢焦点的 App 停掉（实测微信会把刚启动的 App 盖住）。
    for pkg in ("com.tencent.mm", "com.tencent.mobileqq"):
        shell("am", "force-stop", pkg)
    shell("input", "keyevent", "KEYCODE_HOME")
    time.sleep(1)

    size = screen_size()
    dpi = screen_density()
    print(f"\n设备：{size[0]}×{size[1]}px @ {dpi}dpi"
          f"（1dp = {dpi/160:.3f}px）")

    # 串行采集（两个 App 共用 sqflite，同时跑会 BUSY）
    cap_o = capture("原版", ORIGINAL_PKG, ORIGINAL_ACTIVITY,
                    "orig-today", args.wait_orig)
    cap_u = capture("我们", OURS_PKG, None,
                    "ours-today", args.wait_ours)

    # 元素对比
    print("\n=== 元素对比 ===")
    rows = compare_nodes(cap_o, cap_u, dpi)
    ok = sum(1 for r in rows if r["status"] == "OK")
    diff = sum(1 for r in rows if r["status"] == "DIFF")
    miss = sum(1 for r in rows if r["status"] == "MISSING_IN_OURS")
    extra = sum(1 for r in rows if r["status"] == "EXTRA_IN_OURS")
    print(f"  一致 {ok} / 偏差 {diff} / 缺失 {miss} / 多出 {extra}")

    # 像素对比
    print("\n=== 像素对比 ===")
    if args.no_pixel:
        pix = {"error": "已跳过（--no-pixel）"}
        print("  已跳过")
    else:
        heat = os.path.join(OUT, "diff-heatmap.png")
        pix = pixel_diff(cap_o["screenshot"], cap_u["screenshot"], heat)
        if pix.get("error"):
            print(f"  ✗ {pix['error']}")
        else:
            print(f"  差异占比 {pix['ratio']}%")

    # 报告
    rp = write_report(cap_o, cap_u, rows, pix, dpi, size)
    print(f"\n✓ 报告：{rp}")
    print(f"✓ 产物目录：{OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
