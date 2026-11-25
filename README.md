# 小芽成长 · 家庭版（Sprout Family）

一个面向**单个家庭**的儿童英语分级学习 App：分级内容 + 每日计划 + 时长管控 + 成长激励。

**完全单机运行**——没有后端、没有账号、不需要联网。所有数据都在设备本地的 SQLite 里，
内容资源由家长通过「资源包」或「网络清单」自行导入。

---

## 特性

| 模块 | 能力 |
| --- | --- |
| 分级体系 | P1–P24 共 24 级，入门 / 提高 / 进阶 / 熟练四阶段 |
| 每日计划 | 核心必做 + 拓展选做；支持重新生成、换一换、家长手动完成 |
| 时长管控 | 视频 / 音频各自独立的每日额度与单次额度，只累计**有效播放** |
| 词句库 | 间隔重复复习（1/2/4/7/15/30 天），掌握判定，词卡游戏 |
| 跟读与配音 | 录音 + 本地规则打分（不接 ASR，评分语义是「开口努力度」） |
| 测级 | 6 档 12 题阶梯，答对就往上，给出建议起始级别 |
| 成长小屋 | 树等级、成长币、徽章、扭蛋装饰 |
| 内容功能 | 主题合集、播单、课包（顺序解锁）、多版本媒体、字幕、收藏 |
| 报告 | 日报 / 周报 / 月报 + 启蒙维度（词汇 / 跟读 / 互动） |
| 家长中心 | 本地 PIN 保护；孩子档案、额度、禁看、设置、数据导出 |
| 资源导入 | 离线 `.ukids` 资源包 / JSON 清单文件 / 网络 manifest，支持 m3u8 |

---

## 技术栈

| 层 | 选择 |
| --- | --- |
| UI | Flutter 3.x / Dart 3.x，响应式适配手机 / 平板 / 电视横屏 |
| 本地库 | `sqflite`（SQLite），schema 版本迁移 |
| 媒体 | `video_player`（含 HLS）、`just_audio` + `audio_service`（后台音频） |
| 压缩包 | `archive`（zip 解压，流式写盘） |
| 通知 | `flutter_local_notifications` |

---

## 目录结构

```text
.
├─ .gitignore
├─ README.md
├─ CHANGELOG.md
├─ CONTRIBUTING.md
├─ .editorconfig
├─ ukids_family/
│  ├─ client/                 Flutter 应用（唯一的代码）
│  │  ├─ lib/
│  │  │  ├─ local/            本地数据层（SQLite repo / 导入 / 校验）
│  │  │  ├─ screens/          页面
│  │  │  └─ ...
│  │  ├─ test/                单元测试 + widget 测试
│  │  ├─ test_shots/          截图回归
│  │  └─ pubspec.yaml
│  ├─ docs/                   正式文档
│  │  ├─ 单机化评估.md         架构决策记录
│  │  ├─ 资源导入规范.md       资源包 / manifest 格式（用户手册）
│  │  └─ 开发进度.md
│  ├─ scripts/                素材生成脚本（Python）
│  └─ testdata/               参考资源包 + 测试视频
└─ archive/                   ⚠️ 历史存证，**不进 Git**
   ├─ reverse-engineering/    逆向分析产物（~10 GB）
   ├─ screenshots/            调试截图
   ├─ reports/                阶段报告
   └─ releases/               原版 APK
```

> `archive/` 已在 `.gitignore` 里整个忽略。它只是本地留档，不参与构建。

---

## 快速开始

```bash
cd ukids_family/client

flutter pub get
flutter run                    # 调试运行（连真机或模拟器）
flutter build apk --release    # 出安装包
```

### 测试

```bash
flutter analyze      # 期望 0 error / 0 warning
flutter test         # 全部单元 + widget 测试
```

---

## 导入内容

App 本身**不带任何内容**。装好后先到「家长中心 → 拓展 → 资源库」导入资源，
孩子端才会有东西可看。

三条通道：

| 通道 | 输入 | 素材在哪 |
| --- | --- | --- |
| 离线资源包 | `.ukids`（zip） | 解压到 app 私有目录，完全离线 |
| 清单文件 | `.json` | 素材在本地或网络 |
| 网络地址 | manifest URL | NAS / 网盘 |

格式说明、打包方法、常见问题见 **[docs/资源导入规范.md](ukids_family/docs/资源导入规范.md)**。

参考包：`ukids_family/testdata/sample-series.ukids`（内含 1 部内容 / 3 集，其中 1 集故意缺文件用来演示容错）。

---

## 数据与隐私

- 所有数据保存在设备本地 SQLite（`<appSupport>/ukids.db`）
- 没有账号、没有令牌、不上传任何数据
- 卸载 App 会连同导入的素材一起删除；需要备份请用「家长中心 → 导出家庭数据」

---

## 文档

| 文档 | 内容 |
| --- | --- |
| [单机化评估](ukids_family/docs/单机化评估.md) | 为什么去掉后端、做了什么、还剩什么 |
| [资源导入规范](ukids_family/docs/资源导入规范.md) | 资源包 / manifest 格式 |
| [开发进度](ukids_family/docs/开发进度.md) | 各模块完成情况 |
| [CHANGELOG](CHANGELOG.md) | 版本历史 |
| [CONTRIBUTING](CONTRIBUTING.md) | 提交规范 |

历史报告（阶段总结、逆向分析、UI 验证记录）在 `archive/reports/`，不随仓库分发。
