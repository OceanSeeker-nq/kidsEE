# 本次工作汇总（2026-11-24）

> 从零到跑通官方接口，拿到 P1–P24 全量数据，建立资源库。
> 这份文件是索引，细节见各分项文档。

---

## 一、最终成果

### 数据（官方接口实测）

| 文件 | 内容 | 行数 |
|---|---|---|
| [out/full/3_daily_tasks.csv](ukids_analysis/out/full/3_daily_tasks.csv) | 每日播放内容明细 | 1522 |
| [out/full/4_word_cards.csv](ukids_analysis/out/full/4_word_cards.csv) | 词卡全字段 | 6053 |
| [out/full/6_word_highlight.csv](ukids_analysis/out/full/6_word_highlight.csv) | 词级字幕时间轴 | 30180 |
| [out/full/2_phases.csv](ukids_analysis/out/full/2_phases.csv) | 24 阶段总表 | 24 |
| [out/playback/每日播放表_全阶段.csv](ukids_analysis/out/playback/每日播放表_全阶段.csv) | 每天播什么 | 1522 |

### 资源库

```
resources/
├── 01_视频/     16 IP / 44 季   ⬜ 待填 507 个 mp4
├── 02_音频/     同上            ⬜ 待填 507 个 mp3
├── 03_词卡/
│   ├── 音频/    1364 个 mp3     ✅ 已下载 30MB
│   └── 图片/    1292 张         ✅ 已下载 22MB
├── 04_封面/     506 张          ✅ 已下载 249MB
└── 05_字幕/     44 季目录       ⬜ 会员限制
```

**已下载 3162 个文件，约 300MB。**

---

## 二、关键结论

### 官方数据结构（实测）

| 项 | 值 |
|---|---|
| 阶段 | 24 个（P1–P24），分 4 个 Level |
| 每阶段 | 30 天 |
| 每天内容 | P1–P3 是 3 集，P4+ 是 2 集 |
| 唯一内容 | 507 个（1522 条播放记录去重） |
| 唯一词 | 1360 个 |
| 难度 | P1-6:300-500 / P7-12:500-1000 / P13-18:1000-2500 / P19-24:2500+ |
| 剑桥对标 | P1-6剑少1级 / P7-12剑少2级 / P13-18剑少3级+KET / P19-24 PET |
| 实际系列 | P1-P3 只用 Super Simple Songs，P4-P6 只用开口说英语 |

### 各资源可获取性

| 资源 | 状态 | 原因 |
|---|---|---|
| 封面图 | ✅ 可下载 | 公开 CDN |
| 词卡图片 | ✅ 可下载 | 公开 CDN |
| 词卡发音 | ✅ 可下载 | 公开 CDN（需 URL 编码处理中文） |
| 视频 | ❌ 抓不到 | 阿里云 STS，15 分钟过期，播放器直连绕过代理 |
| 视频音频 | ❌ 抓不到 | 同上，且接口不单独下发 |
| 单集时长 | ❌ 接口不下发 | 只有当天总时长 |
| 完整字幕 | ❌ 会员限制 | 非会员 `subtitleUrl=null` |

---

## 三、技术链路（已还原）

### 播放链路

```
GET /coreapp/play/video/V9/down?id=<videoId>
  → playAuth（base64 阿里云 STS Token）
  → 解码得 PlayDomain=video.ukids.cn, MediaId, ExpireTime(15分钟)
  → 播放器用 Token 换 m3u8（不走 HTTP 代理）
```

### 字幕链路

```
播放器 → downLoadSubtitle(getSubtitleUrl(), ipId)
       → 校验 .srt 结尾
       → 下载 → SrtUtils.p() 解析
```

srt 格式（从解析代码逆推）：
```
1@00:00:08,220 --> 00:00:10,900@bicycle@自行车
```
`序号@时间轴@英文@中文`，`@` 分隔，空行分段。

### 接口鉴权

所有请求带 25+ 头，其中 `req-id = MD5(随机10位 + 服务器校准时间戳)`，
动态生成，**无法离线重放**。所以只能靠 App 实际操作 + 抓包。

---

## 四、踩过的坑

| 问题 | 原因 | 解决 |
|---|---|---|
| APK 装不上模拟器 | 只有 ARM 库，模拟器是 x86 | 改用真机 |
| 真机装不上 | Android 16 要求 arsc 不压缩+4字节对齐 | apktool 重建 + zipalign |
| App 不信任证书 | 无 pinning，但也没装 CA | 改 smali 让 `checkServerTrusted` 直接 return |
| 部分接口仍 unknown ca | 第三方 SDK 用自己的 SSL 配置 | 不影响主接口，忽略 |
| 8080 端口被占 | 之前误装到主环境的 mitmproxy 残留进程 | 换 18080 端口 |
| 插件抓不到数据 | 主域名是 `fastapi.ukids.cn`，最初漏了 | 补进 TARGET_HOSTS |
| 中文 URL 下载失败 | urllib 不自动编码 | `urllib.parse.quote` |
| 目录结构错 | 按天切分成 2148 个目录 | 改成按 IP/季，44 个 |

---

## 五、文档索引

| 文档 | 用途 |
|---|---|
| [复现可行性评估.md](复现可行性评估.md) | 现有数据能支撑到什么程度、还缺什么 |
| [GROWTH_PLAN_AUDIT.md](GROWTH_PLAN_AUDIT.md) | 备料清单核对报告（已修正） |
| [P1-备料清单.md](P1-备料清单.md) | P1 规格（已对齐官方） |
| [一年资源总表.md](一年资源总表.md) | P1-P12 资源规划（已对齐官方） |
| [resources/README.md](resources/README.md) | 资源库使用说明 |
| [PLAYBACK_CHAIN.md](ukids_analysis/out/playback_probe/PLAYBACK_CHAIN.md) | 播放链路逆向详情 |
| [FULL_REPORT.md](ukids_analysis/out/full/FULL_REPORT.md) | 全量数据报告 |

### 工具脚本（ukids_analysis/tools/）

| 脚本 | 用途 |
|---|---|
| `capture_growth.py` | 抓成长计划接口 |
| `capture_subtitle_full.py` | 抓字幕 URL + srt 原文 |
| `collect_subtitles.py` | srt 按 IP/季 归位 |
| `fetch_all.py` | 全量拉取 P1-P24 |
| `build_playback_schedule.py` | 生成每日播放表 |
| `download_covers.py` | 下载封面/词卡图 |
| `download_word_audio_mt.py` | 多线程下载词卡音频 |
| `verify_alignment.py` | 校验文档数字与官方一致 |
| `rebuild_resources.py` | 重建资源目录 |

---

## 六、待办

| 项 | 说明 |
|---|---|
| ⬜ 填写视频 | 507 个 mp4，按 `_清单.md` 命名 |
| ⬜ 填写音频 | 507 个 mp3（视频转） |
| ⬜ 字幕 | 等开会员后抓，或自己撰写 |
| ⬜ 词卡图片补全 | 1360 词中 1292 张，缺 68 个（官方无图） |

---

## 七、环境恢复

如果换了会话，恢复环境的方法：

```powershell
# 1. 确认设备连接
adb devices

# 2. 启动抓包（按需换插件）
cd C:\Users\whyli\Desktop\ukids
.\.venv-capture\Scripts\mitmdump.exe -s ukids_analysis\tools\capture_growth.py --listen-port 18080 --set block_global=false

# 3. 建立链路（另开终端）
adb -s b55fb389 reverse tcp:18080 tcp:18080
adb -s b55fb389 shell settings put global http_proxy 127.0.0.1:18080

# 4. 用完清理
adb -s b55fb389 shell settings put global http_proxy :0
adb -s b55fb389 reverse --remove-all
```

手机：realme RMX3706，Android 16，已装补丁版 APK（`ukids-v3-final.apk`）。
