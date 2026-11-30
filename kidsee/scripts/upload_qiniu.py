#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
把文件 / 目录上传到七牛云 Kodo（华东）。

第一次运行会让你填 AK / SK，之后记住，不用再填。

    python upload_qiniu.py

默认传输：P1.kidsee + 它的解压目录，到桶 kidee 的 P1/ 下面。

常用参数：
    --src PATH          本地文件或目录，可写多次（覆盖默认）
    --prefix P1/        远端前缀（默认 P1/）
    --threads 8         并发分片数（默认 8）
    --chunk-mb 4        分片大小（默认 4）
    --files-parallel 8  同时上传的文件数（小文件多时提速明显，1=串行）
    --dry-run           只列清单，不真传
    --force             忽略远端已有，强制重传
    --reset             重新填 AK/SK

断点续传：中断后重跑同一条命令即可，已传完的分片不会重传。
"""
import argparse
import base64
import concurrent.futures
import getpass
import hashlib
import json
import os
import sys
import threading
import time
import urllib.error
import urllib.request

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

HERE = os.path.dirname(os.path.abspath(__file__))
CFG = os.path.join(HERE, "qiniu_config.json")
HOST = "https://upload-z0.qiniup.com"          # 华东
BUCKET = "kidee"

DEFAULT_SRCS = [
    r"E:\video-res\out\all-phases\P1"
]


# ---------------------------------------------------------------- 工具

def human(n):
    for u in ("B", "KB", "MB", "GB", "TB"):
        if abs(n) < 1024:
            return f"{n:.1f} {u}"
        n /= 1024
    return f"{n:.1f} PB"


def md5_file(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(8 << 20), b""):
            h.update(b)
    return h.hexdigest()


# ---------------------------------------------------------------- 配置

def load_config(force_reset=False):
    if not force_reset and os.path.exists(CFG):
        try:
            with open(CFG, "r", encoding="utf-8-sig") as f:
                cfg = json.load(f)
            if cfg.get("ak") and cfg.get("sk"):
                return cfg
        except Exception:
            pass

    print("=" * 58)
    print("首次配置七牛云")
    print("=" * 58)
    print("AK/SK 获取：https://portal.qiniu.com/user/key")
    print(f"桶：{BUCKET}    区域：华东   上传域名：{HOST}\n")

    ak = input("AccessKey: ").strip()
    sk = getpass.getpass("SecretKey（输入不显示）: ").strip()
    if not ak or not sk:
        print("AK/SK 不能为空")
        sys.exit(1)

    cfg = {"ak": ak, "sk": sk, "bucket": BUCKET, "host": HOST}
    with open(CFG, "w", encoding="utf-8") as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)
    try:
        os.chmod(CFG, 0o600)
    except Exception:
        pass
    print(f"\n已保存到 {CFG}（已加入 .gitignore）\n")
    return cfg


# ---------------------------------------------------------------- 断点续传

class Resume:
    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()
        self.data = {}
        if os.path.exists(path):
            try:
                with open(path, "r", encoding="utf-8") as f:
                    self.data = json.load(f)
            except Exception:
                self.data = {}

    def get(self, key):
        with self.lock:
            return self.data.get(key)

    def put(self, key, info):
        with self.lock:
            self.data[key] = info
            self._flush()

    def drop(self, key):
        with self.lock:
            if key in self.data:
                del self.data[key]
                self._flush()

    def _flush(self):
        tmp = self.path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self.data, f)
        os.replace(tmp, self.path)


# ---------------------------------------------------------------- 上传

class Uploader:
    def __init__(self, ak, sk, bucket, host):
        self.ak = ak
        self.sk = sk
        self.bucket = bucket
        self.host = host

    def token(self, key):
        from qiniu import Auth
        # 分片上传（mkblk/mkfile）必须用桶级 scope（不带 key）。
        # 带 key 的 scope 在 mkfile 阶段会因 SDK 的 scope 编码与服务端
        # 解析不一致而报 403 "key doesn't match with scope"，任何文件名都会中招。
        return Auth(self.ak, self.sk).upload_token(self.bucket, None, 7 * 86400)

    def post(self, url, body, token, ctype="application/octet-stream"):
        req = urllib.request.Request(url, data=body, method="POST")
        req.add_header("Content-Type", ctype)
        req.add_header("Authorization", "UpToken " + token)
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                return json.loads(r.read().decode("utf-8"))
        except urllib.error.HTTPError as e:
            detail = e.read().decode("utf-8", errors="replace")[:300]
            raise RuntimeError(f"HTTP {e.code}: {detail}") from None
        except Exception as e:
            raise RuntimeError(str(e)) from None

    def upload(self, local, key, chunk_bytes, threads, resume, on_progress=None):
        size = os.path.getsize(local)
        token = self.token(key)
        encoded = base64.urlsafe_b64encode(key.encode("utf-8")).decode("ascii")

        chunks = []
        off = 0
        while off < size:
            n = min(chunk_bytes, size - off)
            chunks.append((len(chunks), off, n))
            off += n

        prev = resume.get(key) or {}
        done = dict(prev.get("ctxs", {})) if prev.get("size") == size else {}
        if not done:
            resume.put(key, {"size": size, "ctxs": {}})

        def send(c):
            i, offset, n = c
            with open(local, "rb") as f:
                f.seek(offset)
                data = f.read(n)
            err = None
            for attempt in range(3):
                try:
                    r = self.post(f"{self.host}/mkblk/{n}/{offset}", data, token)
                    return i, r.get("ctx"), None
                except Exception as e:
                    err = str(e)
                    time.sleep(2 * (attempt + 1))
            return i, None, err

        pending = [c for c in chunks if str(c[0]) not in done]
        if on_progress:
            sent = sum(c[2] for c in chunks if str(c[0]) in done)
            on_progress(sent, size, len(done), len(chunks))

        with concurrent.futures.ThreadPoolExecutor(max_workers=threads) as pool:
            futs = [pool.submit(send, c) for c in pending]
            for f in concurrent.futures.as_completed(futs):
                i, ctx, err = f.result()
                if err:
                    raise RuntimeError(f"分片 {i} 失败：{err}")
                done[str(i)] = ctx
                resume.put(key, {"size": size, "ctxs": done})
                if on_progress:
                    sent = sum(c[2] for c in chunks if str(c[0]) in done)
                    on_progress(sent, size, len(done), len(chunks))

        ctxs = ",".join(done[str(c[0])] for c in chunks)
        r = self.post(f"{self.host}/mkfile/{size}/{encoded}",
                      ctxs.encode("utf-8"), token, "text/plain")
        if "key" not in r:
            raise RuntimeError(f"合并失败：{r}")
        resume.drop(key)
        return r


# ---------------------------------------------------------------- 清单

def build_tasks(srcs, prefix, no_wrapper_for_dirs):
    """文件 -> prefix+文件名；目录 -> prefix+相对路径（或 prefix+目录名/相对路径）。"""
    tasks = []
    for src in srcs:
        src = src.rstrip("\\/")
        if not os.path.exists(src):
            print(f"[跳过] 不存在：{src}")
            continue
        if os.path.isfile(src):
            tasks.append((src, prefix + os.path.basename(src)))
            continue
        root = prefix if no_wrapper_for_dirs else prefix + os.path.basename(src) + "/"
        for dirpath, _, files in os.walk(src):
            for fn in files:
                full = os.path.join(dirpath, fn)
                rel = os.path.relpath(full, src).replace("\\", "/")
                tasks.append((full, root + rel))
    return tasks


def remote_size(ak, sk, bucket, key):
    try:
        from qiniu import Auth, BucketManager
        ret, _ = BucketManager(Auth(ak, sk)).stat(bucket, key)
        return int(ret["fsize"]) if ret and "fsize" in ret else None
    except Exception:
        return None


# ---------------------------------------------------------------- 主流程

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", action="append", default=None,
                    help="本地文件或目录，可多次给")
    ap.add_argument("--prefix", default="P1/", help="远端前缀（默认 P1/）")
    ap.add_argument("--threads", type=int, default=8, help="并发分片数（默认 8）")
    ap.add_argument("--chunk-mb", type=int, default=4, help="分片大小 MB（默认 4）")
    ap.add_argument("--files-parallel", type=int, default=8,
                    help="同时上传的文件数（默认 8；1 为串行）")
    ap.add_argument("--dry-run", action="store_true", help="只列清单")
    ap.add_argument("--force", action="store_true", help="强制重传")
    ap.add_argument("--reset", action="store_true", help="重新填 AK/SK")
    args = ap.parse_args()

    try:
        import qiniu  # noqa: F401
    except ImportError:
        print("缺少依赖，先执行：")
        print("  python -m pip install qiniu")
        sys.exit(1)

    cfg = load_config(args.reset)
    ak, sk, bucket, host = cfg["ak"], cfg["sk"], cfg["bucket"], cfg["host"]

    prefix = args.prefix
    if prefix and not prefix.endswith("/"):
        prefix += "/"

    srcs = args.src or DEFAULT_SRCS

    # 文件走 prefix+文件名，目录内容直接铺在 prefix 下
    tasks = []
    for s in srcs:
        s2 = s.rstrip("\\/")
        if not os.path.exists(s2):
            print(f"[跳过] 不存在：{s2}")
            continue
        if os.path.isfile(s2):
            tasks.append((s2, prefix + os.path.basename(s2)))
        else:
            for dirpath, _, files in os.walk(s2):
                for fn in files:
                    full = os.path.join(dirpath, fn)
                    rel = os.path.relpath(full, s2).replace("\\", "/")
                    tasks.append((full, prefix + rel))

    if not tasks:
        print("没有可上传的文件")
        sys.exit(1)

    total = sum(os.path.getsize(p) for p, _ in tasks)
    print("=" * 58)
    print(f"桶 {bucket}   区域 华东   {host}")
    print(f"文件 {len(tasks)} 个，合计 {human(total)}")
    print(f"分片并发 {args.threads}   文件并发 {args.files_parallel}   分片 {args.chunk_mb} MB   前缀 {prefix}")
    print("=" * 58)

    if args.dry_run:
        for p, k in tasks[:40]:
            print(f"  {human(os.path.getsize(p)):>10}  {k}")
        if len(tasks) > 40:
            print(f"  … 还有 {len(tasks)-40} 个")
        return

    up = Uploader(ak, sk, bucket, host)
    resume = Resume(os.path.join(HERE, "_upload_resume.json"))

    t_all = time.time()

    # 小文件多时，瓶颈是每个文件的 HTTP 往返，串行会很慢；
    # 外层线程池同时传多个文件，--files-parallel 1 即回到原串行模式。
    n_par = max(1, args.files_parallel)
    items = list(enumerate(tasks, 1))
    out_lock = threading.Lock()
    done_files = [0]
    done_bytes = [0]
    active = {}          # key -> 当前文件已传字节
    bar_last = [0.0]

    def run_one(item):
        i, (path, key) = item
        size = os.path.getsize(path)
        with out_lock:
            print(f"\n[{i}/{len(tasks)}] {key}  {human(size)}")

        if not args.force:
            rs = remote_size(ak, sk, bucket, key)
            if rs == size:
                with out_lock:
                    done_files[0] += 1
                    print("  已存在，跳过")
                return "skip"

        def cb(sent, tot, nd, nc):
            with out_lock:
                prev = active.get(key, 0)
                done_bytes[0] += sent - prev
                active[key] = sent
                now = time.time()
                if n_par == 1:
                    # 串行：单文件进度条（原行为）
                    if now - bar_last[0] < 1.0 and nd < nc:
                        return
                    pct = sent / tot * 100 if tot else 100
                    bar = "#" * int(pct / 3)
                    print(f"\r  {bar:<32} {pct:5.1f}%  {human(sent)}/{human(tot)}",
                          end="", flush=True)
                else:
                    # 并行：总进度行，1 秒刷一次
                    if now - bar_last[0] < 1.0:
                        return
                    pct = done_bytes[0] / total * 100 if total else 100
                    print(f"\r  总进度 {pct:5.1f}%  {human(done_bytes[0])}/{human(total)}"
                          f"   完成 {done_files[0]}/{len(tasks)}  上传中 {len(active)}",
                          end="", flush=True)
            bar_last[0] = now

        t0 = time.time()
        try:
            up.upload(path, key, args.chunk_mb << 20, args.threads, resume, cb)
            cost = time.time() - t0
            spd = size / cost if cost else 0
            with out_lock:
                sent = active.pop(key, 0)
                done_bytes[0] += size - sent
                done_files[0] += 1
                print(f"\r  {'完成':<32} {cost:.1f}s  {human(spd)}/s")
            return None
        except Exception as e:
            with out_lock:
                active.pop(key, None)
                done_files[0] += 1
                print(f"\r  失败：{e}")
            return (key, str(e))

    if n_par == 1:
        results = [run_one(it) for it in items]
    else:
        with concurrent.futures.ThreadPoolExecutor(max_workers=n_par) as pool:
            results = list(pool.map(run_one, items))

    ok = sum(1 for r in results if r is None)
    skip = sum(1 for r in results if r == "skip")
    failed = [r for r in results if r not in (None, "skip")]

    print("\n" + "=" * 58)
    print(f"总耗时 {(time.time()-t_all)/60:.1f} 分钟")
    print(f"成功 {ok}   跳过 {skip}   失败 {len(failed)}")
    if failed:
        for k, e in failed[:10]:
            print(f"  {k}: {e}")
        print("\n重跑同一条命令会断点续传。")
        sys.exit(1)
    print("\n全部完成")


if __name__ == "__main__":
    main()
