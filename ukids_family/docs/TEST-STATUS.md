# 测试状态快照

> 更新时间：2026-11-25
> **当前基线：后端 509 项 / Flutter 98 项，全绿**
> 本文记录测试体系与历史修复；未完成项见 [剩余工作台账.md](剩余工作台账.md)

## 一、已建立的测试体系

| 层 | 位置 | 说明 |
| --- | --- | --- |
| Widget 视觉测试 | `client/test/visual/all_screens_visual_test.dart` | 8 页面 × 3 尺寸，检测溢出 |
| Widget 交互测试 | `client/test/interaction/navigation_test.dart` | 点击、输入、导航 |
| Widget 渲染测试 | `client/test/interaction/words_render_test.dart` | 关键控件存在性 |
| 扭蛋开蛋动画 | `client/test/visual/gacha_reveal_test.dart` | 4 尺寸 + 3 稀有度 |
| 跟读反馈 | `client/test/visual/recorder_feedback_test.dart` | 星级映射 + 波形 |
| 单词配图 | `client/test/visual/word_visual_test.dart` | emoji/图片/字母块 + 发音按钮 |
| 错误分类 | `client/test/visual/playback_error_test.dart` | 7 类错误识别 |
| 报告分享卡片 | `client/test/visual/report_share_card_test.dart` | 溢出/宽度/空数据 |
| 音量统计（B2） | `client/test/visual/recorder_amplitude_test.dart` | dB 换算 / 静音占比 / 空帧 |
| 单词游戏题目 | `client/test/interaction/word_game_test.dart` | 选项构造 / 句子排除 |
| 基础设施自检 | `client/test/support/` | harness + fake 数据 |
| 后端接口测试 | `server/tools/check-*.mjs` | **509 项**（含扭蛋 25 + 游戏 11 + 推荐 9） |

## 二、测试通过情况（当前）

### Flutter：98 项全通过

```
flutter test
→ 00:05 +98: All tests passed!
flutter analyze
→ 0 error / 0 warning
```

### 后端：509 项全通过（24 个套件）

```
node tools/run-all-tests.mjs
→ 全部通过
```

| 套件 | 项数 |
| --- | --- |
| smoke-test.mjs | 76 |
| check-placement.mjs（测级 + 三遍） | 45 |
| check-family-home.mjs（家庭主页） | 39 |
| check-stage1.mjs | 34 |
| check-diagnostics.mjs（网络诊断） | 33 |
| check-parents.mjs（双家长） | 32 |
| check-point-words.mjs（点读） | 31 |
| check-feedback.mjs | 30 |
| check-backup.mjs | 28 |
| check-difficulty.mjs（U值） | 28 |
| check-stage2.mjs | 25 |
| check-gacha.mjs（扭蛋） | 25 |
| check-word-game.mjs（单词游戏 · P0） | 11 |
| check-recommend.mjs（听听推荐 · P2） | 9 |
| check-stage3.mjs | 22 |
| check-dubbing.mjs（配音） | 22 |
| check-collections.mjs | 20 |
| check-concurrent.mjs | 19 |
| check-revoke.mjs | 18 |
| check-seasons.mjs | 17 |
| check-coins.mjs（成长币） | 14 |
| check-day-flow.mjs | 11 |
| check-softlock.mjs | 8 |
| check-stages.mjs / check-quiet.mjs | 6 + 6 |

### 盲区改善情况

本轮直接打靶补了两个套件：

| 原盲区 | 现状 |
| --- | --- |
| 录音 peak/silenceRatio 未覆盖 | ✅ `recorder_amplitude_test.dart` 锁换算逻辑；服务端打分分支已有断言 |
| 单词游戏判分 | ✅ `word_game_test.dart` + `check-word-game.mjs`（11 项） |
| 推荐算法 | ✅ `check-recommend.mjs`（9 项） |

### ❗ 仍需实机、无自动覆盖的

- 任务完成后是否真的回写到服务端（B1 端到端）
- 徽章是否在任务完成时真的弹出
- 点读气泡是否真的会在播放中触发
- 音量分在真机上是否真的大声/小声不同

这些依赖真实点击与 TTS，模拟器不稳定。

## 三、本轮修复的真实问题

### 1. `_ServerField` 的 Row 溢出 44px（登录页）

**现象**：390px 屏幕下登录页底部「服务器地址 http://10.0.2.2:3000」溢出。

**根因**：`Row` 里 `Text('服务器地址')` + `Spacer()` + `Text(url)`，
右侧 URL 文本无约束，左侧标题固定宽度，中间 Spacer 无法压缩。

**修复**：改为 `Expanded` 包裹 URL 文本 + 右对齐 + ellipsis。

### 2. `Pill` 组件的 Flexible 陷阱

**现象**：`Row(mainAxisSize.min)` + `Flexible` 组合算出 0 可用宽度，
报出「overflowed by 99xxx pixels」这种荒谬数字。

**根因**：`Flexible` 在 min 尺寸 Row 里如果没有外部宽度约束，
可用空间被算成 0，文本宽度算成 0 但仍尝试绘制。

**修复**：给 `Container` 加 `BoxConstraints(maxWidth)` 提供有限约束，
同时保留 `Flexible + ellipsis`。

### 3. 登录方式切换在窄屏溢出

**现象**：`SegmentedButton` 带图标时，320~390px 屏幕放不下两个选项。

**修复**：三档自适应 ——
- ≥420px：带图标
- 360~420px：纯文字
- <360px：自绘等宽切换条

### 4. 测试包装器缺 Scaffold（假阳性）

**现象**：今日页报「overflowed by 99794 pixels」，单独测试却没问题。

**根因**：`wrapWithScope` 只包了 `MaterialApp`，
`PopupMenuButton` 需要 `Material` 祖先，渲染异常导致溢出。

**修复**：默认包 `Scaffold(body: child)`，登录页例外（它自带 Scaffold）。

### 5. 探索页空货架与高度不足

**现象**：电影货架显示「这里还没有内容」，听听货架卡片被切。

**修复**：
- 空货架不渲染
- 货架高度 250/220 → 300/268

### 6. 演示内容形态缺失

**现象**：`form=film/nursery/course` 都是 0 条。

**修复**：
- 新建 `seed-forms.mjs`：分配 nursery / course / audio_scene
- 新建 `seed-films.mjs`：生成 3 部「剧场版」电影

现在分布：`series 11 / film 3 / audio_album 6 / nursery 2 / course 1`

## 四、已知限制

| 项 | 说明 |
| --- | --- |
| Flutter 语义树 | `uiautomator dump` 在部分页面拿不到节点，需先触摸激活 |
| golden 截图字体 | 已加载系统微软雅黑，但仍需人工确认渲染 |
| 真机截图自动化 | 家长中心 PIN 页语义树为空，需固定坐标 |

## 五、截图产物

### Widget golden 截图（25 张）

`docs/screenshots/widget/`
```
login_phone.png / login_tablet.png / login_tv.png
home_phone.png / home_tablet.png / home_tv.png
explore_phone.png / explore_tablet.png / explore_tv.png
growth_phone.png / growth_tablet.png / growth_tv.png
me_phone.png / me_tablet.png / me_tv.png
words_phone.png / words_tablet.png / words_tv.png
speaking_phone.png / speaking_tablet.png / speaking_tv.png
guide_phone.png / guide_tablet.png / guide_tv.png
challenge_dialog_phone.png
```

### 真机截图（模拟器 1080×2400）

`docs/screenshots/device/`
```
F01-home.png      287KB  今日页（四环节齐全）
F02-explore.png   247KB  探索页
F03-words.png     341KB  词句库
F04-growth.png    287KB  成长页
F05-me.png        297KB  我的页
F06-parent-gate.png 193KB 家长验证
G01-gate.png             家长验证（重测）
```
