# 小芽成长 · 家庭版（Sprout Family）

一个面向单个家庭的儿童英语「分级 + 每日计划 + 时长管控」应用，包含 **Flutter 客户端** 和 **Node.js 后端**。产品形态参考了小小优趣公开可见的 P1–P24 分级、每日看听任务、独立视频/音频额度、家长报告等核心机制，但代码、界面、文案、品牌和演示内容均为本项目的独立实现。

- 客户端：Flutter 3.38 / Dart 3.10，响应式适配电视横屏、平板和手机；支持遥控器方向键焦点。
- 后端：Node.js 22 + Express 5 + `node:sqlite`（WAL），单进程即可运行。
- 存储：默认本机磁盘；可切换阿里云 OSS，媒体播放走 OSS 签名直连，不占家庭服务器的 3 Mbps 带宽。
- 演示数据：24 个级别、4 个阶段、20 条内容、48 集、2 个演示孩子档案（可关闭）。

> 本目录中的演示视频/音频/封面均为脚本生成的合成素材，仅用于功能验证，不包含原产品的内容或素材。详见 [docs/家庭版复刻对比报告.md](docs/家庭版复刻对比报告.md)。

---

## 1. 已实现的核心能力

| 模块 | 能力 |
| --- | --- |
| 分级体系 | P1–P24 共 24 级，入门/提高/进阶/熟练四阶段；级别目标（年龄、词汇、小时数、阶段说明）可查看 |
| 每日计划 | 每级一套计划模板；核心视频 + 核心音频为必做，拓展视频/音频可选；支持重新生成、换一换（每天最多 3 次）、家长手动完成 |
| 视频额度 | 每日额度 + 单次额度（分钟），只累计**有效播放**；额度用完锁定；家长可解锁本次 15 分钟或加额度 |
| 音频额度 | 与视频完全独立的一套每日/单次额度，规则同上 |
| 有效播放 | 播放器每 15 秒心跳上报；暂停、退后台不累计；服务端按剩余额度截断；进度续播；≥80% 记为完成 |
| 每日闭环 | 任务完成得星；全部必做完成额外加星；连续完成天数；级别进度按核心内容有效观看次数计算 |
| 报告 | 日报、周报、月报；视频/音频时长、分类占比、计划完成率、连续天数、周目标、月历热力图 |
| 家长中心 | 家长密码进入；孩子概览、报告、额度调整、计划模板、内容管理、设备管理、账号安全 |
| 家庭播单 | 多播单、每单最多 500 集、排序、锁定、首页固定播单；锁定播单儿童不可见；受限内容自动过滤 |
| 字幕 | 每集多字幕轨（WebVTT/SRT）、默认轨、默认语言；家长可禁止播放器切换；支持外链字幕 |
| 家长控制 | 禁看内容、限制浏览更高级别、仅英文内容、设备上限（1–20 台）、每日应用内提醒 |
| 播放器 | 续播、倍速、上下集、字幕、随机、列表/单集循环、定时关闭、跳过片头片尾、视频只听模式、自动下一集、播单队列、±10 秒 |
| 数据与账号 | 家庭数据 JSON 导出（不含凭据哈希）；忘记 PIN 用家庭密码重置 |
| 内容管理 | 新建/编辑/归档内容；封面上传；视频/音频上传（自动探测时长）或填写 HTTPS 外链；按级别/角色/类型组织 |
| 发现与详情 | 按类型、级别、分类筛选，搜索、收藏；内容详情、剧集列表、收藏、最近播放 |
| 设备 | 6 位配对码；电视端免账号登录；设备上限、设备列表与移除；家长令牌 30 分钟过期 |
| 安全 | scrypt 密码/PIN 哈希；HMAC 访问令牌；HMAC 短时媒体地址；HTTP Range 206 流式播放；登录/PIN 限速 |

未实现的功能、与原版的行为差异和原因，见 [对比报告](docs/家庭版复刻对比报告.md)。

---

## 2. 架构与目录

```text
浏览器 / 电视浏览器 / Windows
        │  HTTPS
        ▼
┌──────────────────────────────┐
│ Express 5 (:3000)            │
│  /api/*   业务 API            │
│  /media/* 封面静态资源         │
│  /*       Flutter Web 构建产物│
└───────┬──────────────┬───────┘
        │              │
        │              └── 签名 URL ──► 阿里云 OSS（媒体直连）
        ▼
  SQLite + 本地上传目录
```

```text
ukids_family/
├─ client/                 Flutter 客户端（android / web / windows）
│  ├─ lib/                 业务代码（约 2 万行）
│  ├─ build/web/           已构建的 Web 客户端（后端直接托管）
│  └─ pubspec.yaml
├─ server/
│  ├─ src/                 Express、SQLite、学习算法、媒体、OSS
│  ├─ tools/               CSV 导入器、冒烟测试
│  ├─ data/                SQLite、上传文件、演示媒体、内容清单
│  └─ package.json
├─ docs/
│  ├─ screenshots/         验收截图
│  └─ 家庭版复刻对比报告.md
├─ scripts/                演示素材生成脚本
├─ testdata/               上传测试用 60 秒视频
└─ README.md
```

主要数据表：`families`、`users`、`profiles`、`levels`、`settings`、`profile_settings`、`contents`、`episodes`、`content_restrictions`、`episode_subtitles`、`playlists`、`playlist_items`、`plan_templates`、`plan_template_items`、`daily_plans`、`daily_tasks`、`quota_rules`、`quota_usage`、`quota_overrides`、`play_sessions`、`watch_progress`、`content_progress`、`favorites`、`history`、`devices`、`star_ledger`、`audit_log`。

---

## 3. 快速开始

### 3.1 前置条件

- Node.js **22.19+**（需要内置 `node:sqlite`）
- 可选：`ffmpeg` / `ffprobe`（上传时自动读取时长；没有也能用，需在上传时手填时长）
- 仅重新构建客户端时需要 Flutter **3.38+**
- 首次安装依赖需要联网；安装完成并可访问依赖后可离线运行

### 3.2 启动后端

```bash
cd server
npm install
npm start
```

默认监听 `0.0.0.0:3000`，启动后访问 <http://127.0.0.1:3000>。后端会自动：

1. 创建 `server/data/sprout.db` 及表结构；
2. 写入 24 个级别、24 套计划模板、默认额度规则；
3. 若数据库为空，导入 `server/data/content-manifest.json` 的演示内容；
4. 托管 `client/build/web` 中已构建的客户端。

健康检查：`GET /health`（注意不是 `/api/health`）。

### 3.3 首次登录与安全设置

初始凭据来自环境变量；如果未设置，使用以下默认值：

| 项目 | 默认值 | 环境变量 |
| --- | --- | --- |
| 家庭账号 | `parent` | `ADMIN_USERNAME` |
| 家庭密码 | `family123` | `ADMIN_PASSWORD` |
| 家长密码 / PIN | `1234` | `FAMILY_PIN` |

账号和 PIN 只在**首次建库**时写入数据库。初始化完成后：

1. 登录客户端 → 我的 → 家长中心，输入 PIN；
2. 在“账号与安全”里修改家庭密码和家长 PIN，或导出家庭数据；
3. 忘记 PIN 时，在家长验证弹窗点“忘记家长密码？”，用家庭密码重置；
4. 若要改登录名，目前需重建数据库或直接改库；建议首次部署前就设好 `ADMIN_USERNAME`。

**生产环境务必先设置 `ADMIN_PASSWORD`、`FAMILY_PIN`、`APP_SECRET` 再首次启动。**

演示提示只在客户端以 `--dart-define=DEMO_MODE=true` 构建时出现；默认关闭。演示孩子档案由 `DEMO_PROFILES=on` 控制，部署前可设为 `off` 并删除/重建数据库。

---

## 4. 配置项

后端读取 `server/.env`（`dotenv`）或进程环境变量。

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `PORT` | `3000` | 监听端口 |
| `HOST` | `0.0.0.0` | 监听地址 |
| `APP_NAME` | `小芽成长` | 应用显示名 |
| `APP_NAME_EN` | `Sprout Family` | 英文名 |
| `APP_SECRET` | 自动生成 | 令牌/媒体签名密钥；不设时写入 `server/data/.app-secret`。**多实例部署必须显式统一** |
| `APP_TIMEZONE` | `Asia/Shanghai` | 业务时区 |
| `DAY_CUTOFF_HOUR` | `4` | 逻辑日切换点，凌晨 4 点前算前一天 |
| `ADMIN_USERNAME` | `parent` | 首次建库的家长账号 |
| `ADMIN_PASSWORD` | `family123` | 首次建库的家长密码 |
| `FAMILY_PIN` | `1234` | 首次建库的家长 PIN（4–8 位数字） |
| `DEMO_PROFILES` | `on` | 首次建库是否创建朵朵/安安演示档案；`off` 关闭 |
| `STORAGE_MODE` | `local` | `local` 或 `oss` |
| `DATA_DIR` | `server/data` | 数据根目录 |
| `DB_PATH` | `$DATA_DIR/sprout.db` | SQLite 路径 |
| `PUBLIC_BASE_URL` | 空 | 外部访问根地址，如 `https://kids.example.com`；分离部署或签名媒体需要 |
| `CORS_ORIGIN` | `*` | 允许的客户端来源，多个用逗号分隔 |
| `FFPROBE_PATH` | `ffprobe` | ffprobe 可执行文件路径 |
| `LOG_REQUESTS` | 未设为 `0` 时开启 | 访问日志开关 |
| `OSS_REGION` | 空 | OSS 地域 ID，如 `oss-cn-hangzhou` |
| `OSS_BUCKET` | 空 | Bucket 名 |
| `OSS_ACCESS_KEY_ID` | 空 | RAM 用户 AccessKey |
| `OSS_ACCESS_KEY_SECRET` | 空 | RAM 用户 Secret |
| `OSS_ENDPOINT` | 空 | 地域 Endpoint，如 `oss-cn-hangzhou.aliyuncs.com` |
| `OSS_PUBLIC_BASE` | 空 | 可选的自定义/CDN 域名 |

客户端构建期变量：

| 变量 | 说明 |
| --- | --- |
| `API_BASE` | API 根地址。同源部署留空；分离部署设为 `https://api.example.com` |
| `DEMO_MODE` | `true` 时登录页/PIN 弹窗显示演示凭据提示；默认不显示 |

示例文件：[`server/.env.example`](server/.env.example)。

---

## 5. 客户端构建与运行

### 5.1 Web（推荐，电视/手机/平板通用）

```bash
cd client
flutter pub get
flutter build web --release
```

构建产物在 `client/build/web`，重启后端即可访问。

若前后端不同源：

```bash
flutter build web --release --dart-define=API_BASE=https://api.example.com
```

### 5.2 Windows

```bash
cd client
flutter run -d windows
```

默认请求 `http://127.0.0.1:3000`。登录页“服务器地址”也可修改。

### 5.3 Android / 电视 APK

`client/android` 脚手架已生成，但本机没有 Android SDK，因此**没有产出 APK**。安装 Android SDK 后可执行：

```bash
cd client
flutter build apk --release --dart-define=API_BASE=https://kids.example.com
```

小米电视/盒子安装后，用遥控器方向键操作；界面已做焦点和 TV 横屏适配。未验证真机遥控器与硬解兼容性。

### 5.4 开发模式

```bash
# 终端 1
cd server && npm run dev

# 终端 2
cd client && flutter run -d chrome
```

---

## 6. 部署建议（阿里云 2C4G / 3 Mbps）

### 6.1 最简拓扑

- ECS 只跑 Node（API + Web 静态文件 + SQLite）。
- 媒体文件放 OSS，播放走 OSS 签名 URL。
- 封面也可放 OSS 或留在 ECS（体积小）。
- 前后端同域，由 Nginx/Caddy 反代到 `127.0.0.1:3000`。

这样 3 Mbps 只需承载页面、API、封面上传，不承载视频流。

### 6.2 HTTPS 反向代理

Caddy 示例：

```caddy
kids.example.com {
    encode zstd gzip
    reverse_proxy 127.0.0.1:3000
}
```

Nginx 示例：

```nginx
server {
    listen 443 ssl http2;
    server_name kids.example.com;

    client_max_body_size 4g;   # 与后端单文件上限一致

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 300s;
    }
}
```

后端已开启 `trust proxy`。使用 HTTPS 后把 `PUBLIC_BASE_URL` 设为公网地址，避免签名媒体生成 `http://` 地址。

### 6.3 进程守护

```bash
# 任选其一
pm2 start src/index.js --name sprout-family
# 或 systemd: ExecStart=/usr/bin/node /opt/sprout/server/src/index.js
```

SQLite 为单进程写模型，**不要开多个 Node 实例共用同一个库**。家庭规模（2–4 人）单实例足够。

### 6.4 备份

需要备份：

- `server/data/sprout.db`（以及运行时的 `-wal`、`-shm`）
- `server/data/.app-secret`（若不使用 `APP_SECRET`）
- `server/data/media/`（local 模式下的上传与演示媒体）

建议低峰期执行：

```bash
sqlite3 server/data/sprout.db ".backup '/backup/sprout-$(date +%F).db'"
tar czf /backup/media-$(date +%F).tgz server/data/media
```

不要只复制 `sprout.db` 而漏掉 WAL，可能丢失最近数据。

---

## 7. 阿里云 OSS

### 7.1 Bucket 与权限

1. 创建 Bucket，读写权限设为**私有**。
2. 与 ECS 同地域，减少上传延迟。
3. 创建 RAM 用户，仅授予该 Bucket 的 `oss:PutObject`、`oss:GetObject`（按前缀 `media/*` 更佳）。
4. 把 AccessKey 写入服务器环境变量，不要提交到代码库。

```dotenv
STORAGE_MODE=oss
OSS_REGION=oss-cn-hangzhou
OSS_BUCKET=your-bucket
OSS_ENDPOINT=oss-cn-hangzhou.aliyuncs.com
OSS_ACCESS_KEY_ID=...
OSS_ACCESS_KEY_SECRET=...
PUBLIC_BASE_URL=https://kids.example.com
```

### 7.2 行为说明

- 家长在内容编辑页上传视频/音频时，文件先到 ECS，再由服务器 PUT 到 OSS，随后删除本地临时文件。
- 播放鉴权时返回 4 小时有效的 OSS 签名 GET 地址，客户端直连 OSS；**ECS 不转发视频流**。
- 封面图当前仍存本机 `server/data/media/uploads/images/`，通过 `/media/uploads/images/*` 提供。
- 已存在的本地上传媒体不会自动迁移到 OSS；需要在家长中心重新上传。
- 家长中心已提供“外链媒体”和“外链字幕”入口：可直接填写 HTTPS 媒体地址与时长，或填写 `.vtt`/`.srt` 字幕地址，不经过 ECS 上传。适合先用 OSS 工具直传大文件，再把地址录入内容库。
- 若 3 Mbps 上传大文件太慢，建议先用 OSS 工具/局域网完成上传，再在家长中心填外链。

### 7.3 成本与流量提醒

- OSS 外网下行流量和请求数会计费；家庭用量通常很低，但仍建议设置流量包/告警。
- 不要把 AccessKey 放进客户端；客户端只会拿到短期签名 URL。

---

## 8. 内容准备与导入

### 8.1 通过家长中心上传（推荐）

1. 家长中心 → 内容管理 → 新建内容；
2. 选择类型（视频/音频）、级别、核心/拓展、分类、年龄；
3. 上传封面；
4. 进入内容详情 → 添加剧集 → 上传视频/音频，或选择“外链媒体”填写 HTTPS 地址与时长；
5. 需要字幕时，在剧集上添加字幕轨：上传 `.vtt`/`.srt` 或填写外链地址，设置语言、显示名与默认轨；
6. 内容状态设为 `active`（上架），儿童端即可看到。

支持格式：MP4/M4V/WebM/MOV、MP3/M4A/AAC/WAV/OGG；字幕 WebVTT/SRT；封面 PNG/JPG/JPEG/WebP/SVG。单个媒体上限 4 GB，图片上限 12 MB。

**编码建议**：Web 端使用 H.264 + AAC 的 MP4（`-movflags +faststart`），音频使用 MP3/M4A。避免依赖浏览器不支持的编码/封装。

### 8.2 CSV 批量导入

模板：`server/data/import-template.csv`。

```bash
cd server
node tools/import-content.js data/import-template.csv            # 预演
node tools/import-content.js data/import-template.csv --apply    # 写入
```

- 一行 = 一集；相同 `series_title` 合并为一条内容。
- 必需列：`series_title,type,level,role,episode_title`。
- 媒体放在 `server/data/media/videos/` 或 `server/data/media/audio/`，封面放在 `server/data/media/covers/`。
- 缺媒体时加 `--allow-missing-media`，内容会以 `draft` 状态写入，补文件后再上架。

### 8.3 内容覆盖说明

演示库只覆盖 P3、P5、P7…P21 等隔级内容（20 条、48 集）。没有内容的级别会回退借用最近级别的可用内容，以保证计划和播放不中断；正式使用前应把每个常用级别补齐。

---

## 9. 使用流程

### 9.1 家长首次配置

1. 登录 → 选择/创建孩子档案（昵称、头像、生日、当前级别）；
2. 家长中心 → 设置每日视频/音频额度与禁播时段；
3. 家长中心 → 计划模板，确认每级的必做/选做内容与目标分钟；
4. 内容管理 → 上传自己的内容并上架，按需添加字幕轨或外链媒体；
5. 家庭设置 → 按需配置禁看内容、级别浏览限制、仅英文、默认字幕语言、跳过片头片尾、设备上限与每日提醒；
6. 播单 → 编排固定队列，可锁定或设为孩子首页播单；
7. 设备 → 生成 6 位配对码，在电视端输入；
8. 账号与安全 → 可修改家庭密码/PIN，或用家庭密码重置忘记的 PIN；可导出家庭数据 JSON。

### 9.2 孩子端

- 首页：今日计划、视频/音频剩余额度、继续观看、推荐、家庭播单；计划未完成时可按家长设定的时间显示应用内提醒；
- 看完/听完任务后自动完成，获得星星；必做全部完成有额外奖励；
- 额度用完或进入禁播时段会锁定播放器，需家长 PIN 解锁（本次 15 分钟）；
- 播放器：字幕轨选择/关闭、上一集/下一集、随机、列表/单集循环、定时关闭、跳过片头片尾、视频只听模式、自动下一集倒计时；
- 成长页：P1–P24 旅程、当前级别进度、连续天数、徽章、最近记录；
- 我的：切换孩子、收藏、最近播放、家长中心入口。

### 9.3 电视端

- 浏览器打开同一地址；登录页切到“电视配对”，输入家长中心生成的 6 位码；
- 也可直接用家庭账号登录；
- 方向键移动焦点，OK 确认，返回键退出播放层。

---

## 10. 测试

```bash
cd server
npm test
```

冒烟测试覆盖 76 项：健康检查、登录、鉴权、家长 PIN、设置、设备、家长概览、24 级、首页计划、额度、日/周/月报、周目标读写恢复、内容库/详情、管理端内容、播放设置读写与恢复、内容禁看、家庭播单（创建/加入/过滤/锁定/排序/删除）、数据导出（含播单且不含凭据哈希）、外链媒体、字幕轨、忘记 PIN、模板、配对码、Flutter Web 静态页。

客户端静态检查：

```bash
cd client
flutter analyze
```

当前仅有 info 级提示，无 error/warning。

手工验收截图在 `docs/screenshots/`：桌面首页、手机首页/详情、1280 电视首页与遥控器焦点、内容编辑与封面上传。

---

## 11. 已知限制

- **没有 Android APK**：本机无 Android SDK；Web 客户端已可用，Android 脚手架待打包。
- **仅中文界面**：未接入多语言资源。
- **字幕有格式边界**：支持多轨 WebVTT/SRT、默认语言与家长禁止切换；不支持同屏双语、ASS/SSA 特效、字体/字号设置。
- **无音轨切换、清晰度/线路切换、硬解选择**：只能播放源文件默认音轨与单一码率。
- **无下载/离线、投屏、后台音频、系统推送、小组件**：浏览器形态不支持或未实现；每日提醒仅在应用内显示。
- **定时关闭/只听模式仅前台可靠**：浏览器退后台仍会暂停，不能锁屏或关机。
- **无课程、单词卡、跟读评测、UGC、会员支付**：不属于家庭版 P0，详见对比报告。
- **无微信登录、短信、多个监护人账号**：家庭版使用单家庭账号 + PIN；设备有数量上限，但没有 2 台并发/同网认证。
- **报告导出是 JSON 数据包**：没有 PDF/图片报告、社交分享或账号注销。
- **改密/移除设备不会立即撤销旧令牌**：旧令牌仍可用到过期（访问令牌 30 天、家长令牌 30 分钟）。
- **Flutter Web 的视频能力受浏览器限制**：建议标准 MP4/H.264/AAC；电视浏览器兼容性需按具体机型验证。
- **单机 SQLite**：不支持多实例水平扩展；家庭规模足够。
- **无自动更新**：升级即替换代码和客户端构建产物。
- **无 DRM**：本机媒体走签名地址，OSS 走 4 小时签名 URL，有效期内仍可被转发。

---

## 12. 清洁室声明

本项目未复制小小优趣的 APK 代码、资源、课程包、音视频、UI 素材、品牌或原创文案。只使用了公开可查的产品结构信息（P1–P24 级别顺序、四阶段划分、级别目标量级、每日“看/听”与时长管理的产品概念）作为需求参照。演示媒体由 `scripts/generate_media.py` 合成，封面由 `scripts/generate_brand.py` 生成。请勿把原产品的内容或商标用于本项目的公开发布。
