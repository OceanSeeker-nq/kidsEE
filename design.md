# kidsEE / 小芽成长 · UI Design System Specification

## Android 手机 · Android 平板 · Android TV（iOS 预留）

**文档版本：** V2.0
**上一版本：** V1.0（2026-11-30，iOS + Android TV 双端，与实际代码错位）
**修订日期：** 2026-12-01
**代码基线：** `kidsee/client`（Flutter 3.x / Dart 3.x）
**设计风格：** Warm Minimal · 儿童友好 · International

---

# 00. V2.0 修订说明（必读）

## 0.1 为什么要重写

V1.0 是按「iOS 手机 + Android TV」双端框架写的，与项目实际情况有三处根本性错位：

| 维度 | V1.0 假设 | 实际情况 |
| --- | --- | --- |
| 技术栈 | 原生 iOS + 原生 Android TV | 单一 Flutter 代码库，三端共用 |
| 平台重心 | TV 为主、手机为辅 | **手机 + 平板是一等公民**，TV 是第二形态 |
| 平板 | 全文未提 | **一等公民**（`expanded` / `large` 档已实装两栏与侧栏） |
| 色板 | 蓝灰 `#2563EB` + 深色 TV 主题 | 奶油底 `#FAF6EB` + 森林绿 `#245E44`，**全站单一浅色主题** |

V1.0 若直接执行，会导致：主力平台（Android 手机/平板）在规范里没有正式定义，而唯一被详细定义的 iOS 端当期并不开发。

## 0.2 V2.0 的核心改动

1. **重排平台优先级**：Android 手机 + 平板为一等公民，Android TV 为第二形态，iOS 为预留（无当期开发义务）。
2. **Token 全部改写为「代码反向提取」**：色板、间距、圆角、字号一律以 [theme.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/theme.dart) 的真实实现为准，不再另立一套。
3. **布局规范改写为 [responsive.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/responsive.dart) 的 5 档 WindowSize**，取代 V1.0 里与代码无关的画布尺寸表。
4. **iOS 章节降级为预留**：保留结构与预留位，全部标记为 `FUTURE`，不产生当期验收项。
5. **新增「现有实现快照」章节**：如实记录已满足 / 缺失 / 冲突，作为后续迭代的待办基线。

> [!IMPORTANT]
> 本规范的权威优先级是 **代码 > 文档**。凡是文档与 [theme.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/theme.dart) / [responsive.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/responsive.dart) 不一致的，以代码为准并回头修文档，而不是反过来为文档重写主题层。

---

# 01. 文档说明与规范等级

## 1.1 设计目标

建立一套**以 Android 手机与 Android 平板为双主力、Android TV 为第二形态**的 UI Design System，保证：

1. 同一份 Flutter 代码在三种终端形态下都有明确、可验收的视觉标准。
2. Design Token 单一来源（Single Source of Truth），全部落在 `theme.dart`。
3. 响应式分档唯一来源，全部落在 `responsive.dart`。
4. TV 遥控器与触摸、鼠标键盘三种输入方式均可完整操作。
5. iOS 端的结构预留，降低未来移植成本，但**不产生当期工作量**。

## 1.2 规范等级

| 等级 | 标识 | 定义 | 违反后果 |
| --- | --- | --- | --- |
| 强制规范 | `MANDATORY` | 平台要求或可用性底线 | 阻断验收 |
| 推荐规范 | `RECOMMENDED` | 官方建议 / 行业最佳实践 | 记录，酌情修 |
| 项目规范 | `PROJECT` | 本项目自行决定的标准 | 需在本文档留痕 |
| 可选规范 | `OPTIONAL` | 按业务取舍 | 无 |
| 预留规范 | `FUTURE` | iOS 等未开发端的结构预留 | **当期不验收** |

> 项目自定义数值**不得**被表述为 Apple 或 Google 的强制标准。

## 1.3 官方规范依据

### Android 手机 / 平板

- Material Design 3 — https://m3.material.io/
- Material 3 Window Size Classes — https://developer.android.com/develop/ui/compose/layouts/adaptive
- Android 无障碍 — https://developer.android.com/guide/topics/ui/accessibility
- Flutter Adaptive & Responsive — https://docs.flutter.dev/ui/adaptive-responsive

### Android TV / Google TV

- Android TV Design — https://developer.android.com/design/ui/tv
- TV Focus System — https://developer.android.com/design/ui/tv/guides/styles/focus-system
- Navigation on TV — https://developer.android.com/design/ui/tv/guides/foundations/navigation-on-tv
- TV 安全区 — https://developer.android.com/design/ui/tv/guides/foundations/layouts

### iOS（`FUTURE`，仅作预留参考）

- Human Interface Guidelines — https://developer.apple.com/design/human-interface-guidelines/

### 国际通用标准

- WCAG 2.2 Level AA — https://www.w3.org/TR/WCAG22/
- ISO 9241-110 / ISO 9241-210 — https://www.iso.org/

---

# 02. Design Principles 设计原则

| 原则 | 本项目的具体含义 |
| --- | --- |
| Clarity | 儿童用户不看说明书也能找到「今天要做什么」 |
| Consistency | 同一语义在手机/平板/TV 上是同一个 Token、同一套断点 |
| Simplicity | 不用装饰替代信息；渐变与光斑只做氛围，不抢层级 |
| Accessibility | 对比度、触控目标、遥控可达、文字缩放四项为底线 |
| Adaptability | 5 档 WindowSize 覆盖手机竖屏到 TV，不允许页面级私有阈值 |
| Efficiency | 核心路径（今日计划 → 播放）不超过 2 次操作 |
| Warmth | 儿童向：暖色底、圆角、柔和阴影，避免冷硬工业感 |

**核心原则（继承 V1.0）：**

> 统一品牌，不强制统一组件。
> 统一 Token，不强制统一布局。
> 统一业务逻辑，不强制统一交互。

---

# 03. Design Foundation 基础设计规范

> 本章所有数值 **`MANDATORY` 地**以 [theme.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/theme.dart) 为准。新增颜色/尺寸必须先加进 `theme.dart` 的对应常量类，再在本文档登记。

## 3.1 视觉风格

**Warm Minimal · 奶油底色 + 森林绿主色 · 大圆角 · 柔和阴影**

| 要素 | 取值 | 说明 |
| --- | --- | --- |
| 主背景 | 奶油 `#FAF6EB` | 页面底 |
| 卡片面 | 纸白 `#FFFDF7` | 高于背景一档 |
| 主色 | 森林绿 `#245E44` | 主按钮、选中态文字 |
| 强调色 | 阳光黄 `#F7C357` | 焦点环、奖励、视频语义色 |
| 文字 | 墨绿 `#233D30` | 正文与标题 |
| 圆角 | 10 / 16 / 22 / 28 / pill | 见 3.5 |
| 阴影 | 0.045 alpha 墨绿，blur 28，y 12 | 极轻，靠明暗分层 |

**明确不做的事：**

- 不使用纯黑 `#000000` 背景。
- 不使用 Material 默认紫色 `#6750A4`。
- 不使用高饱和撞色作为大面积填充。
- 渐变仅用于 `PageFrame` 背景与卡片封面，不用于按钮与文字。

## 3.2 Color System 色彩规范 `PROJECT`

### 3.2.1 Primitive — 品牌与中性色

来源：`AppColors`（[theme.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/theme.dart#L5-L30)）

| Token | HEX | 用途 |
| --- | --- | --- |
| `cream` | `#FAF6EB` | 页面背景 |
| `paper` | `#FFFDF7` | 卡片 / 表面 |
| `ink` | `#233D30` | 主文字 |
| `inkSoft` | `#5C6F63` | 次要文字 |
| `moss` | `#3F8B60` | 次级绿、滑块 |
| `forest` | `#245E44` | 主色 / 主按钮 |
| `lime` | `#93C47D` | 成功点缀、焦点底的浅绿端 |
| `sun` | `#F7C357` | 焦点环 / 视频语义 / 奖励 |
| `coral` | `#EE896C` | 错误 / 删除 / 音频警示 |
| `sky` | `#A8D6D6` | 装饰 |
| `lilac` | `#7870B0` | 音频语义色 |
| `peach` | `#F6D7B0` | 装饰 |
| `line` | `#E7E0CF` | 边框 / 分割线 |
| `selectedTint` | `#DDEBDD` | 选中底（chip / 导航 / 高亮） |
| `softLilac` | `#EDE9FA` | 卡片渐变浅紫端 |

### 3.2.2 数据可视化专用色 `MANDATORY`

这两组颜色**已通过色盲（CVD）与对比度验证**，不得随意替换：

| Token | HEX | 验证结论（在 `#FFFDF7` 上） |
| --- | --- | --- |
| `chartVideo` | `#B7791F` | CVD ΔE 27.4 / 正常视觉 ΔE 28.2，均 ≥ 3:1 |
| `chartAudio` | `#6B4EAF` | 同上 |
| `chartTrack` | `#EDE6D6` | 空数据轨道 |

热力色阶 `heatSteps`（单调递减亮度、相邻可见、浅端 2.11:1）：

`#93BC86` → `#6CA46D` → `#4E8F5D` → `#34754B` → `#245E44`

> [!WARNING]
> 空数据日必须用 `chartTrack`，**不能**用色阶第一档 `#93BC86`，否则「零」会被误读为「有数据」。

### 3.2.3 语义色

来源：`buildAppTheme()` 里的 `ColorScheme`

| 语义 | Token | HEX |
| --- | --- | --- |
| primary | `forest` | `#245E44` |
| onPrimary | — | `#FFFFFF` |
| primaryContainer | — | `#DDEBDD` |
| onPrimaryContainer | `forest` | `#245E44` |
| secondary | `sun` | `#F7C357` |
| onSecondary | `ink` | `#233D30` |
| secondaryContainer | — | `#F9E7BB` |
| onSecondaryContainer | — | `#6A4B13` |
| tertiary | `coral` | `#EE896C` |
| onTertiary | — | `#FFFFFF` |
| tertiaryContainer | — | `#F9DED4` |
| onTertiaryContainer | — | `#7E3E2E` |
| error | — | `#B4533F` |
| onError | — | `#FFFFFF` |
| surface | `paper` | `#FFFDF7` |
| onSurface | `ink` | `#233D30` |
| surfaceContainerHighest | — | `#F1ECDF` |
| onSurfaceVariant | `inkSoft` | `#5C6F63` |
| outline | `line` | `#E7E0CF` |
| outlineVariant | — | `#EFE9DB` |
| shadow | — | `#1A233D30`（10% 墨绿） |
| scrim | — | `#66233D30`（40% 墨绿） |
| inverseSurface | `ink` | `#233D30` |
| onInverseSurface | `cream` | `#FAF6EB` |
| inversePrimary | `lime` | `#93C47D` |

### 3.2.4 阶段色

`kStageColors`（入门 / 提高 / 进阶 / 熟练）：

| 阶段 | HEX |
| --- | --- |
| 入门 | `#F4A261` |
| 提高 | `#5C8D89` |
| 进阶 | `#7870B0` |
| 熟练 | `#D28F49` |

### 3.2.5 色彩使用规则 `MANDATORY`

1. 组件一律用语义 `ColorScheme` 或 `AppColors` 常量，**默认不得硬编码 HEX 字面量**。
2. 同一色值在 **≥ 3 处**重复出现时，**必须**提取为 `AppColors` 常量。
3. **不得仅依靠颜色传达状态**（选中/错误/禁用必须另有形状、描边或图标）。
4. 文本与背景必须过对比度检查：正文 ≥ 4.5:1，大字（≥ 18.66px 粗体 / ≥ 24px 常规）≥ 3:1。
5. 语义色不得互相复用：`sun` 不表示错误，`coral` 不表示成功。

> [!NOTE]
> V2.0 将原第 2 条「禁止在 `screens/` 里写 `Color(0xFF...)`」**改为例外清单制**。
> 原因：原文是绝对禁令，但实测有 50+ 处硬编码，其中约 20 处是**合理地**不该 Token 化的。绝对禁令一旦被大面积违反，反而让整条规则失效。
> 分类清单（A 类待收 / B 类豁免）见 **12.2.1**。

## 3.3 Typography 字体规范

### 3.3.1 字体族

| 平台 | 主字体 | 回退链（`fontFamilyFallback`） |
| --- | --- | --- |
| Android 手机 / 平板 / TV | 系统默认（Roboto） | `PingFang SC` → `Microsoft YaHei` → `Noto Sans SC` → `Source Han Sans SC` → `sans-serif` |
| iOS（`FUTURE`） | SF Pro | 同上（PingFang SC 优先） |

### 3.3.2 字阶 `MANDATORY`

来源：`buildAppTheme()` 的 `textTheme`

| Token | 字号 | 行高 | 字重 | 用途 |
| --- | ---: | ---: | --- | --- |
| `displayLarge` | 54 | 1.06 | w900 | 大数字、成长等级 |
| `displayMedium` | 42 | 1.08 | w900 | 页面主标题（宽屏） |
| `displaySmall` | 34 | 1.10 | w900 | 页面主标题（手机） |
| `headlineLarge` | 26 | 1.16 | w800 | 区块标题 |
| `headlineMedium` | 22 | 1.18 | w800 | 卡片组标题 |
| `headlineSmall` | 19 | 1.20 | w800 | 弹窗标题 |
| `titleLarge` | 17.5 | 1.26 | w800 | 列表主行 / AppBar |
| `titleMedium` | 15 | 1.28 | w700 | 列表副行 |
| `titleSmall` | 13.5 | 1.28 | w700 | 小标题 |
| `bodyLarge` | 15 | 1.50 | w400 | 正文 |
| `bodyMedium` | 13.5 | 1.45 | w400 | 次要正文 |
| `bodySmall` | 12 | 1.40 | w400 | 说明 / 时间戳 |
| `labelLarge` | 14 | — | w700 | 按钮文字 |
| `labelMedium` | 12 | — | w700 | 标签 / Chip |
| `labelSmall` | 11 | 1.25 | w700 | 角标 / 极小标签 |

### 3.3.3 TV 与文字缩放 `PROJECT`

| 项 | 取值 | 说明 |
| --- | --- | --- |
| TV 全局缩放 | `TextScaler.linear(1.08)` | 远距离阅读，见 [main.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/main.dart#L108) |
| TV 按钮字号 | `tv ? 17 : 15` | 主按钮 |
| TV 导航字号 | `tv ? 16 : 15` | 侧栏项 |
| 用户缩放上限 | 跟随系统 | 需在 1.3× 下验证不截断 |

### 3.3.4 排版规则 `MANDATORY`

- 正文行高 1.4–1.6。
- 不使用 `FontWeight.w100`–`w200`。
- 重要内容禁止截断；长文本必须 `maxLines` + `TextOverflow.ellipsis` 且有完整内容的可达路径。
- TV 端标题与正文须在 3 米观看距离下可读。
- 多语言内容必须测文本溢出（见 09 章）。

## 3.4 Spacing 间距规范

### 3.4.1 基础刻度 `MANDATORY`

来源：`AppSpace`（[theme.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/theme.dart#L33-L42)），4 的倍数：

| Token | Value |
| --- | ---: |
| `xxs` | 4 |
| `xs` | 8 |
| `sm` | 12 |
| `md` | 16 |
| `lg` | 24 |
| `xl` | 32 |
| `xxl` | 40 |

### 3.4.2 响应式间距 `MANDATORY`

来源：`Responsive`（[responsive.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/responsive.dart)）

| 档位 | `pagePadding` | `cardPadding` | `gap` |
| --- | ---: | ---: | ---: |
| compact | 16 | 16 | 12 |
| medium | 20 | 18 | 14 |
| expanded | 24 | 20 | 16 |
| large | 32 | 22 | 18 |
| xlarge | 40 | 24 | 20 |

> [!IMPORTANT]
> 页面边距**只能**通过 `Responsive.of(context).pagePadding` 或 `PageFrame` 获取。
> `pagePad(context)` 是兼容旧调用点的遗留函数，新代码不要再用。
> **禁止**出现 `width >= 900 ? 32 : 16` 这类页面私有阈值。

## 3.5 Radius 圆角规范

来源：`AppRadius`

| Token | Value | 用途 |
| --- | ---: | --- |
| `sm` | 10 | 小标签、输入框内元素 |
| `md` | 16 | 输入框、次级按钮、导航项 |
| `lg` | 22 | 主按钮、常规卡片 |
| `xl` | 28 | 弹窗、大卡片、泳道 |
| `pill` | 999 | Chip、开关、圆形按钮 |

另有 `CardTheme` 默认圆角 **24**、`SoftCard` 默认 **24**、`TvFocus` 默认 **20**。

## 3.6 Elevation 阴影规范

本项目以**明暗分层**为主，阴影极轻（`PROJECT`）：

| Token | 取值 | 用途 |
| --- | --- | --- |
| E0 | 无阴影 | 页面背景（`PageFrame` 渐变 + 光斑） |
| E1 | `alpha 0.045` / blur 28 / y 12 | `SoftCard`、常规卡片 |
| E2 | `alpha 0.10` / blur 20 / y 8 | Hover（鼠标/触控笔） |
| E3 | 焦点环 + `alpha 0.45` / blur 22 / spread 2 | TV `TvFocus` 焦点态 |

`CardTheme.elevation` 固定为 **0**，依赖底色与描边分层。

## 3.7 Icon 图标规范

| Token | Size | 用途 |
| --- | ---: | --- |
| — | 11 | 角标内图标 |
| — | 20 | Snackbar / 行内 |
| — | 21–23 | 手机底栏 |
| — | 25–27 | TV 底栏 |
| — | 30 | TV 侧栏 |
| — | 40 | 空状态插图 |

规则：

- 统一使用 Material `*_rounded` 系列（`Icons.play_circle_fill_rounded` 等），**不混入其他图标源**。
- 图标必须有明确语义，重要操作**必须**配文字标签，不得只留图标。
- 纯图标按钮必须提供 `Semantics(label:)` 或 `tooltip`。

---

# 04. Platform Layout 平台布局规范

> 本章的唯一权威是 `WindowSize` 五档（[responsive.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/responsive.dart)）。
> V1.0 里的「393×852 pt / 1920×1080 px」画布表已废弃——Flutter 用逻辑像素统一渲染，不存在按平台切画布的概念。

## 4.1 五档 WindowSize `MANDATORY`

| 档位 | 逻辑宽度（dp） | 典型设备 | 导航形态 | 列数 |
| --- | --- | --- | --- | ---: |
| `compact` | < 600 | 手机竖屏 | 底部导航 | 2 |
| `medium` | 600–839 | 手机横屏 / 折叠屏展开 | 底部导航 | 3 |
| `expanded` | 840–1199 | 平板竖屏 / 小平板 | **侧边导航** + 两栏 | 4 |
| `large` | 1200–1599 | 平板横屏 / 桌面窗口 | **侧边导航** + 两栏 | 5 |
| `xlarge` | ≥ 1600 | 大平板 / TV | **侧边导航** + 两栏 | 6 |

**断点常量**（`Breakpoints`）：`600` / `840` / `1200` / `1600`。

> [!IMPORTANT]
> 全项目只认这 5 个名字与 4 个断点。任何页面级 `width >= N` 私有判断都属于违规。
> 历史教训：曾散落 21 个不同阈值、65 处判断，`980/1000/1020/1040/1060` 挤在 80dp 内，导致同设备横竖屏切换时不同页面在不同时刻跳变。

**判断用逻辑像素（dp），不碰物理分辨率。**
例如 1240×2772@451dpi 的真我 GT Neo5 逻辑宽约 440dp，落在 `compact`；1080×2400@420dpi 约 411dp，也在 `compact`——两者同档，视觉差异应仅有字号渲染的细微差别。

## 4.2 Responsive 参数矩阵

| 属性 | compact | medium | expanded | large | xlarge |
| --- | ---: | ---: | ---: | ---: | ---: |
| `pagePadding` | 16 | 20 | 24 | 32 | 40 |
| `cardPadding` | 16 | 18 | 20 | 22 | 24 |
| `gap` | 12 | 14 | 16 | 18 | 20 |
| `gridColumns` | 2 | 3 | 4 | 5 | 6 |
| `gridCardAspect` | 0.78 | 0.82 | 0.86 | 0.88 | 0.90 |
| `contentMaxWidth` | ∞ | ∞ | 900 | 1200 | 1440 |
| `useSideNav` | ✗ | ✗ | ✓ | ✓ | ✓ |
| `useTwoPane` | ✗ | ✗ | ✓ | ✓ | ✓ |
| `showHeroArt` | ✗ | ✓ | ✓ | ✓ | ✓ |

**`contentMaxWidth` 的必要性：** 宽屏若让正文铺满 1600dp，一行超过 100 字符，阅读体验崩坏。超出的部分留白居中。

## 4.3 Android 手机 `MANDATORY`

- 尊重 `SafeArea`（`PageFrame` 已内置）。
- 触控目标 **≥ 48×48 dp**（Material 3 标准，比 iOS 的 44pt 更严，取严）。
- 主按钮高度 52dp，`filledButton` 最小尺寸 `52×52`。
- 竖屏单列为主；横屏（`medium`）允许并排小卡片。
- 支持系统文字缩放，1.3× 下不得截断。

## 4.4 Android 平板（一等公民）`MANDATORY`

平板不是手机的大号版本，必须利用横向空间：

| 要求 | 实现方式 | 现状 |
| --- | --- | --- |
| 侧边导航替代底部导航 | `Responsive.useSideNav`（≥ 840dp） | ✅ 已实装 |
| 列表 / 详情两栏 | `Responsive.useTwoPane`（≥ 840dp） | ✅ 已实装（首页、我的、家长端多页） |
| 内容最大宽度封顶 | `Responsive.contentMaxWidth` | ✅ 已实装 |
| 网格列数随档位递增 | `Responsive.gridColumns` | ✅ 已实装 |
| **平板专属主题调整** | `buildAppTheme()` 的平板维度 | ❌ **缺失**（见 12.2） |

> [!WARNING]
> **平板的真实 gap**：目前平板是靠布局自动适配「蹭」到的，而不是被当作独立形态设计过。
> `buildAppTheme(tv: bool)` 是二值 API，没有平板维度——字号、密度、触控尺寸在平板上与手机完全一致。
> 这是 V2.x 的首要待办，不做会导致平板上文字偏小、控件偏挤。

## 4.5 Android TV `MANDATORY`

### 4.5.1 安全区

| 项 | 1080p 参考值 |
| --- | ---: |
| 左右安全边距 | 约 5% → **48 dp** |
| 上下安全边距 | 约 5% → **27 dp** |

关键交互元素与重要文本必须在安全区内；背景图可延伸至全屏。

### 4.5.2 布局

- 强制横屏，拒绝竖屏。
- 侧边导航（`useSideNav`）或顶部导航。
- 内容卡片间距不小于 `gap`，焦点放大后不得与相邻卡片重叠。
- 所有交互必须 D-pad 可达，**不允许只支持 Swipe**。
- 不使用「触摸 / 鼠标悬停」作为唯一触发方式。
- 全局文字缩放 `1.08`。

### 4.5.3 分辨率验证矩阵

| 分辨率 | 逻辑宽度（典型） | 档位 | 必测 |
| --- | --- | --- | --- |
| 1280×720 | ≈ 960dp | `expanded` | ✅ |
| 1920×1080 | ≈ 960–1280dp | `expanded` / `large` | ✅ |
| 3840×2160 | ≈ 1280–1920dp | `large` / `xlarge` | ✅ |

> TV 的 `tvMode` 目前是**手动开关**（设置页勾选 / Web 加 `?tv=1`），见 `app_state.dart` 的 `tvMode`。
> 它**不**等同于物理设备检测。验收时必须显式确认开关状态，避免把「平板开 TV 模式」当成「TV 设备」。

---

# 05. Component Library 组件库规范

> 本章分三部分：
> **5.A** 基础控件（Material 封装）· **5.B** 项目自研组件（`widgets.dart` 全部 18 个）· **5.C** 页面私有组件（`screens/` 内复用组件）
>
> 权益来源：所有参数以代码为准。改组件时先改代码，回头同步本章。

---

## 5.A 基础控件

### 5.A.1 Button

来源：`filledButtonTheme` / `outlinedButtonTheme` / `textButtonTheme`

| 类型 | 高度 | 最小宽度 | 圆角 | 字号 |
| --- | ---: | ---: | ---: | ---: |
| Primary（Filled） | 52 / TV 58 | 52 / TV 64 | 18 | 15 / TV 17 |
| Secondary（Outlined） | 48 / TV 56 | 48 / TV 64 | 16 | 14 / TV 16 |
| Ghost（Text） | 由 padding 决定 | — | — | 14 / TV 16 |
| Icon | 按图标容器 | ≥ 48 | pill | — |
| Destructive | 同 Primary，`coral` 系 | — | 18 | — |

状态：`Default` / `Focused` / `Pressed` / `Disabled` / `Loading`

> 异步按钮（提交类）**必须**用 `AsyncActionButton`（5.B.6），不要手写 `_busy` 旗标。

### 5.A.2 Input

来源：`inputDecorationTheme`

- 填充白底，圆角 16，`contentPadding` 水平 18 / 垂直 16（TV 20）。
- 边框：默认 `line`，聚焦 `moss` 1.8dp，错误 `coral` 1.8dp。
- TV 端**不得**依赖系统软键盘作为唯一输入方式 —— 用 `TvSearchKeyboard`（5.C.1）。
- 错误态必须同时给颜色 + 文案，不能只变红。

### 5.A.3 DropdownButtonFormField `MANDATORY`

使用量：**13 处**（家长端表单为主）。

```dart
DropdownButtonFormField<String>(
  initialValue: value,
  decoration: const InputDecoration(labelText: '媒体'),
  items: const [
    DropdownMenuItem(value: 'video', child: Text('视频')),
    DropdownMenuItem(value: 'audio', child: Text('音频')),
  ],
  onChanged: (v) { if (v == null) return; /* … */ },
)
```

规范：

| 项 | 要求 |
| --- | --- |
| 必须配 label | 用 `InputDecoration(labelText:)`，不得只给 placeholder |
| `onChanged` 必须判 `null` | Flutter 允许回传 null |
| 选项文案 | 单行，不换行；超过 12 字应有更短表达 |
| 宽度 | 在 `LayoutBuilder` 里 `maxWidth >= 620` 走多列，否则单列（家长端已实装） |
| **TV 端** | ⚠️ Material 下拉在遥控器上的行为未经充分验证。TV 端优先改用 `TvFocus` 包裹的列表选择页 |

### 5.A.4 PopupMenuButton `MANDATORY`

使用量：**12 处**。

| 项 | 要求 |
| --- | --- |
| 分隔 | 超过 3 项时用 `PopupMenuDivider` 分组 |
| 多选 | 用 `CheckedPopupMenuItem`（播放器字幕/音轨已用） |
| 危险项 | 「删除」类固定在最后一项，并用 `coral` 前景色 |
| **TV 端** | 弹出菜单需能获得焦点；目前依赖 `DirectionalFocusAction`，需逐处验证 |

### 5.A.5 Slider

来源：`sliderTheme` —— `activeTrackColor: moss`，`inactiveTrackColor: line`，`thumbColor: forest`，`overlay` 12% moss，`trackHeight: 5`。

使用处：播放器进度 / 音量、配音音量。
**TV 端**：Slider 必须支持左右键微调，且焦点环需可见。

### 5.A.6 其他 Material 控件

| 控件 | 使用量 | 说明 |
| --- | ---: | --- |
| `ExpansionTile` | 2 | 家长端折叠面板 |
| `CheckboxListTile.adaptive` | 2 | 用 `.adaptive`，iOS 预留时自动切 Cupertino |
| `Switch` | 设置页 | 走 `SwitchTheme` 默认 |
| `IconButton` | 50+ | 必须配 `tooltip` 或 `Semantics(label:)`（当前普遍缺失，见 12.2） |

---

## 5.B 项目自研组件（`widgets.dart`）

> 这 18 个组件是产品的实际“骨架”，**全部属于 `MANDATORY` 使用基础**。
> 新页面不得另行手写同类结构。

### 5.B.1 PageFrame —— 页面骨架

`widgets.dart:12` · 全应用页面外壳。

| 参数 | 类型 | 默认 | 说明 |
| --- | --- | --- | --- |
| `child` | `Widget` | 必填 | 页面内容 |
| `padded` | `bool` | `true` | 是否应用 `pagePadding` |
| `maxWidth` | `double?` | `null` | 传 null 走 `Responsive.contentMaxWidth` |

结构（自上而下）：

1. `DecoratedBox` 渐变底：`#FDF8EC` → `#F7F1E3` → `#F2F6E9`（左上→右下）
2. 3 个 `_Blob` 光斑（`IgnorePointer` 包裹，不挡点击）：
   - top:-160 right:-100，尺寸 420，`#F7C357` 20% 透明
   - bottom:-180 left:-130，尺寸 460，`#93C47D` 18% 透明
   - top:220 left:-160，尺寸 300，`#A8D6D6` 13% 透明
3. `SafeArea` → `LayoutBuilder` → 水平 padding + `ConstrainedBox(maxWidth)` → `Center`

> [!IMPORTANT]
> `padded: false` 仅用于需要自管边距的页面（如双栏布局）。
> 光斑是氛围装饰，**不得**在其上叠加深色文字区，会影响对比度。

### 5.B.2 BrandMark —— 品牌标识

`widgets.dart:101`

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `size` | 44 | 图标容器边长，圆角 = `size * 0.28` |
| `showText` | true | 是否显示「小芽成长」+「SPROUT FAMILY」 |
| `compact` | false | 副标题隐藏，主标题 17（否则 21） |
| `light` | false | 白字（深色背景用） |

### 5.B.3 SoftCard —— 基础卡片

`widgets.dart:166`

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `padding` | `all(22)` | 内边距 |
| `radius` | 24 | 圆角 |
| `color` | `paper` | 背景 |
| `border` | `line` 80% | 描边 |
| `shadow` | true | E1 阴影（`ink` 4.5% / blur 28 / y 12） |
| `onTap` | null | 非 null 时自动包 `TvFocus` |

状态：`Default` / `Hovered`（浅阴影）/ `Focused`（焦点环）/ `Tappable`

### 5.B.4 TvFocus —— 遥控/键盘焦点环

`widgets.dart:213` · 详见 **6.2**。参数：`borderRadius`(20) / `autofocus`(false) / `focusColor`(`sun`) / `scale`(1.012) / `onTap` / `onLongPress`。

### 5.B.5 NetworkCover —— 网络图封面

`widgets.dart:326` · 自带三态。

| 状态 | 表现 |
| --- | --- |
| `Empty` | url 为空 → 直接占位 |
| `Loading` | 占位图 + 居中 22dp 进度环（可确定进度） |
| `Error` | `errorBuilder` → 占位图 |
| `Loaded` | 正常图（`FilterQuality.medium`） |

占位图：渐变 `#E9DCC1` → `#CFE3CC`，居中白色 75% 透明图标，尺寸 = `(width ?? height ?? 56) * 0.32`。

> 所有网络图片**必须**走此组件，不要直接用 `Image.network`——否则失败时是一片空白。

### 5.B.6 AsyncActionButton —— 异步按钮

`widgets.dart:826` · 自带防重入。

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `label` | 必填 | 按钮文案 |
| `onPressed` | 必填 | `Future<void> Function()?`，null = 禁用 |
| `icon` | null | 前置图标 19dp |
| `filled` | true | true = `FilledButton`，false = `OutlinedButton` |
| `expand` | false | 是否铺满宽度 |
| `color` | null | 覆盖背景色（同时自动白字） |

状态：`Default` / `Busy`（17dp 转圈替代图标 + 文案）/ `Disabled`

> 提交类按钮**一律用此组件**。手写 `if (_busy) return;` 属于违规。

### 5.B.7 AsyncView<T> —— 四态渲染器

`widgets.dart`（`AsyncActionButton` 之后）

```dart
AsyncView<List<Item>>(
  loading: _loading,
  error: _error,
  isEmpty: _items.isEmpty,
  hasData: _items.isNotEmpty,   // 刷新时不闪白
  onRetry: _load,
  emptyTitle: '还没有内容',
  emptyMessage: '去家长中心导入资源吧',
  emptyAction: FilledButton(…),
  builder: (context) => List(…),
);
```

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `loading` / `error` / `isEmpty` | 必填 | 三态判定 |
| `hasData` | false | **关键**：已有数据时 loading 不替换为骨架，避免列表闪烁 |
| `loadingMessage` | `'正在加载…'` | |
| `errorTitle` | `'加载失败'` | |
| `emptyTitle` | `'这里还是空的'` | |
| `emptyIcon` | `Icons.eco_outlined` | |

优先级：`loading && !hasData` → `error` → `isEmpty` → `builder`。

> 新页面**必须**用 `AsyncView` 而不是自己拼三件套。这直接对应 08.2 的状态覆盖要求。

### 5.B.8 BusyGuard —— 防重复提交门闩

非 Widget，纯 Dart 类。

```dart
final _guard = BusyGuard();
onPressed: () => _guard.run(() async { await doSomething(); });
// 读状态：_guard.busy
```

`run()` 已在执行时直接返回 `false`，否则执行并返回 `true`。

### 5.B.9 SectionHeader —— 区块标题栏

`widgets.dart:407`

| 参数 | 说明 |
| --- | --- |
| `title` | 必填，`headlineSmall` |
| `subtitle` | 可选，`bodySmall` |
| `icon` | 可选，34×34 容器，`forest` 底 + `sun` 图标 19dp，圆角 11 |
| `action` | 可选，右侧操作（如「查看全部」） |
| `padding` | 默认 `EdgeInsets.zero` |

### 5.B.10 Pill —— 胶囊标签

`widgets.dart:462` · **高频使用**。

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `label` | 必填 | 单行 + `ellipsis` |
| `color` | `forest` | 文字色，同时自动生成 10% 透明底 |
| `background` | null | 覆盖底色 |
| `icon` | null | 13dp（compact）/ 15dp |
| `compact` | false | 字号 11 / 12.5，padding 9×4 / 12×6，最大宽 180 / 220 |
| `border` | null | 可选描边 |

圆角 `99`（pill）。

> [!WARNING]
> 实现坑（已在代码里注明）：`Row(mainAxisSize: min)` + `Flexible` 会让 `Flexible` 拿到 0 宽度，抛 `overflowed by 99xxx pixels`。
> 当前写法是把 `IntrinsicWidth` 包在外层。修改此组件前先看代码注释。

### 5.B.11 AppProgressBar —— 线性进度

`widgets.dart:524` · 参数：`value`(0–1，自动 clamp) / `color`(`moss`) / `background`(`line`) / `height`(8) / `radius`(99)。
填充部分为渐变：`color` 82% → `color` 100%。

### 5.B.12 ProgressRing —— 环形进度

`widgets.dart:568` · 参数：`value` / `child`(中心内容) / `size`(96) / `stroke`(9) / `color`(`moss`) / `track`(`line`)。
`strokeCap: StrokeCap.round`。

### 5.B.13 StatTile / StatGrid —— 统计瓦片

`widgets.dart:612` / `widgets.dart:677`

`StatTile`：`value`(必填，22/16pt w900) / `label`(必填，`labelSmall`) / `icon` / `color`(`forest`) / `compact`(false)
底色 = `color` 7.5% 透明，圆角 16，padding 16×14（compact 12×10）。

`StatGrid`：`children` / `minTileWidth`(150) / `spacing`(10)
**自适应列数 + 去孤块算法**：先按宽度算列数（下限 2），若 `children.length % columns == 1` 则减 1 列，避免出现「3+1」这种左边 3 块右边一大片空。

### 5.B.14 EmptyState —— 空状态

`widgets.dart:730`

| 参数 | 默认 |
| --- | --- |
| `title` | 必填，`titleLarge` |
| `message` | null，`bodySmall`，居中，最大宽 420 |
| `icon` | `Icons.eco_outlined`，34dp，`moss` |
| `action` | null |

图标容器：76×76 圆，`lime` 18% 透明底。垂直 padding 44。

### 5.B.15 LoadingView —— 加载态

`widgets.dart:780` · `message` 默认 `'正在准备今天的成长计划…'`。
34dp 转圈（`strokeWidth: 3`）+ 16dp 间距 + `bodySmall` 文案。

> [!NOTE]
> 当前**无 Skeleton 实现**（原 V1.0 的 5.6 曾列出 Skeleton，但代码里从未存在）。
> 若需引入，建议新建 `SkeletonBox` 组件而不是改 `LoadingView`。见 12.2 缺口 #10。

### 5.B.16 ErrorView —— 错误态

`widgets.dart:803` · 复用 `EmptyState`，`icon` 固定 `Icons.cloud_off_rounded`，`title` 默认 `'加载失败'`，有 `onRetry` 时附「再试一次」按钮。

### 5.B.17 TvNavigationScope —— 方向键导航根

`widgets.dart:1011` · 详见 **6.3**。全局只能有一个（在 `main.dart` 的 `MaterialApp.builder` 里）。

### 5.B.18 装饰组件

| 组件 | 参数 | 说明 |
| --- | --- | --- |
| `WaveDivider` | `color`(`line`) / `height`(12) | 8 段二次贝塞尔波浪线，`strokeWidth 1.4` |
| `SparkleBackground` | `color`(`sun`) / `count`(7) | `IgnorePointer` + 固定种子 `Random(7)`，42% 透明 |

两者都是纯装饰，**不得**承载信息，也不得拦截手势。

---

## 5.C 页面私有组件（`screens/` 内复用）

### 5.C.1 TvSearchKeyboard —— TV 拼音搜索键盘 `MANDATORY`

`tv_keyboard.dart` · 本项目独有的 TV 输入方案。

**为什么需要：** 遥控器唤起系统软键盘极难用（需用方向键逐个挪虚拟键）。故用「拼音首字母」九宫格。

使用方式：已封装到 `showModalBottomSheet`（`library_screen.dart` `_openTvKeyboard`）：

```dart
showModalBottomSheet<String?>(
  context: context,
  isScrollControlled: true,
  backgroundColor: AppColors.paper,
  builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
    Row(children: [
      Expanded(child: Text('拼音首字母搜索', style: …titleMedium)),
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
    ]),
    StatefulBuilder(builder: (c, setSheetState) => TvSearchKeyboard(onChanged: …)),
  ]),
);
```

| 规则 | 说明 |
| --- | --- |
| 触发条件 | 仅 `state.useTvLayout == true` 时启用 |
| 样式 | `isScrollControlled: true`，背景 `paper`，padding `18/14/18/18` |
| 必需元素 | 标题 + 取消按钮 + 键盘 + 确认按钮 |
| 焦点 | 打开后焦点应落在键盘第一格 |

> TV 端任何文本输入都**必须先考虑**是否能用此键盘，而不是直接用 `TextField`。

### 5.C.2 侧边导航栏

`main.dart` · `_ParentRail` / `_ChildRail`

| 项 | 手机 | TV |
| --- | ---: | ---: |
| 宽度 | 214 | 236 |
| 项 padding | 16×14 | 16×17 |
| 图标 | 22 | 25 |
| 字号 | 15 | 16 |
| 圆角 | 16 | 16 |

选中态：`selectedTint` 底 + `forest` 文字 + `w800`；未选中 `inkSoft` + `w600`。
每项必须包 `TvFocus`。

### 5.C.3 覆盖层与弹层

| 组件 | 位置 | 说明 |
| --- | --- | --- |
| `_OverlayScrim` | `player_screen.dart:3103` | 播放器浮层遮罩，`allowBackdropTap` 控制背景点击 |
| `WordFeedback` | `word_feedback.dart` | 点读即时反馈，走 `OverlayEntry`，不占布局、不挡点击 |
| `GachaRevealDialog` | `gacha_reveal.dart` | 抽卡动画，4 个 `AnimationController`（shake/burst/rise/ring） |
| `BadgeUnlock` | `badge_unlock.dart` | 徽章解锁，3 个 `AnimationController`（enter/rays/sparkle） |
| `ChallengeDialog` | `challenge_dialog.dart` | 挑战弹窗 |
| `ParentGate` | `parent_gate.dart` | 家长 PIN 门禁，含输入 + 错误节流 |
| `ReportShareCard` | `report_share_card.dart` | 分享卡片，固定浅色底（**不得**随主题变） |

> 这些组件包含大量动画。后续做「减少动态效果」适配时（12.2 缺口 #9），优先改这几个。

---

## 5.D 弹层与浮层规范

### 5.D.1 Dialog

来源：`dialogTheme`

- 圆角 28，背景 `paper`，`surfaceTintColor` 透明。
- 标题 `headlineSmall`，正文 `bodyMedium`。
- 必须：明确标题 + 明确主操作 + 明确取消。
- **TV：弹窗打开后焦点必须自动进入弹窗内第一个可交互元素；关闭后焦点必须回到触发元素。**

### 5.D.2 showModalBottomSheet `MANDATORY`

使用量：**12 处**，高频交互，但 V2.0 之前完全未定义。

| 项 | 要求 |
| --- | --- |
| 背景色 | **必须**显式 `backgroundColor: AppColors.paper`（默认会用 surface，可能不一致） |
| 内容高度 | 内容可变时用 `isScrollControlled: true`，并配 `mainAxisSize: MainAxisSize.min` |
| 内容 padding | 统一 `EdgeInsets.fromLTRB(18, 14, 18, 18)` |
| 顶部 | 标题（`titleMedium`）+ 右侧取消 `TextButton` |
| 键盘避让 | 内含输入时用 `Padding(padding: MediaQuery.viewInsetsOf(context))` |
| 关闭 | 必须能通过取消按钮或点击背景关闭；不可设置无法退出的弹层 |
| **TV 端** | ⚠️ **底部弹层在 TV 上是风险项** —— 遥控器焦点进入/退出弹层缺少全局保障。TV 上优先考虑改为全屏页或 `Dialog` |

> [!WARNING]
> 12 处 `showModalBottomSheet` 中，含 `DropdownButtonFormField` 或 `Slider` 的在 TV 上风险最高。
> 做 TV 验收时必须逐个走查。

### 5.D.3 SnackBar

`ink` 底 + `cream` 文字，floating，圆角 14，水平 margin 12。
成功：`check_circle_outline_rounded` + `lime`；失败：`error_outline_rounded` + `coral` + `HapticFeedback.mediumImpact()`。
统一入口：`showAppSnack(context, message, error: bool, long: bool)`。

---

## 5.E 组件命名 `MANDATORY`

统一格式：`Component / Variant / State`

```
Button / Primary / Default
Button / Primary / Focused
Card / Soft / Focused
Navigation / BottomBar / Selected
Dialog / Confirmation / Default
Pill / Compact / Default
AsyncView / Loading / NoData
```

组件名用英文，状态名用英文，业务文案走 i18n。

---

# 06. Android TV Focus System

> 本项目已实装焦点系统，核心为 `TvFocus` + `TvNavigationScope`（[widgets.dart](file:///C:/Users/whyli/Desktop/ukids/kidsee/client/lib/widgets.dart)）。

## 6.1 核心状态 `MANDATORY`

| 状态 | 视觉表达 |
| --- | --- |
| `Default` | 无描边、无缩放 |
| `Focused` | **缩放 + 3dp 描边 + glow** |
| `Pressed` | 缩放 **0.97**（内缩） |
| `Selected` | `selectedTint` 底色 + `forest` 文字 |
| `Disabled` | 降低透明度，无焦点能力 |

## 6.2 焦点视觉（已实装值）

| 属性 | 实际取值 | 说明 |
| --- | --- | --- |
| Scale | **1.012** | 保守值，因为奶油底大圆角卡片放大 1.05 会明显挤压相邻元素 |
| Border | **3 dp**，`sun` `#F7C357` | 恒为 3dp，仅颜色透明/不透明切换（避免布局跳动） |
| Glow | `sun` 45% / blur 22 / spread 2 | |
| Transition | **120 ms**（缩放）/ **140 ms**（描边容器） | 落在 120–200ms 区间内 |
| Hover | `ink` 10% / blur 20 / y 8 | 鼠标/触控笔，与焦点态互不冲突 |

> [!NOTE]
> V1.0 建议的 Scale `1.05` 属于 Google 官方参考区间（1.025 / 1.05 / 1.1），但那是针对深色底、方角卡片的。
> 本项目卡片圆角 24、间距 12–20，1.05 会造成相邻卡片视觉粘连，故取 **1.012**。这是 `PROJECT` 决定，不是任何平台的强制值。

**焦点态必须有非颜色标识**：本项目用「缩放 + 描边 + glow」三重表达，满足不依赖颜色的要求。

## 6.3 焦点移动规则 `MANDATORY`

实现：`TvNavigationScope` = `Shortcuts`（方向键 → `DirectionalFocusIntent`）+ `DirectionalFocusAction` + `FocusTraversalGroup(policy: ReadingOrderTraversalPolicy())`

1. 同区域优先方向移动。
2. 上下进入相邻内容行。
3. 左右进入相邻卡片。
4. 焦点不得无故消失。
5. 页面切换必须有默认焦点。
6. 返回页面尽量恢复原焦点。
7. 弹窗打开焦点进入弹窗。
8. 弹窗关闭焦点返回触发元素。
9. 列表滚动保持焦点元素可见。
10. **不允许焦点死区**（可见可点元素无法通过 D-pad 到达）。

## 6.4 焦点自检清单（TV 验收必跑）

- [ ] 进入每个页面，第一个焦点位置合理（通常是主操作）。
- [ ] 从第一个焦点出发，用 D-pad 能遍历页面所有可交互元素。
- [ ] 连续按同一方向，焦点不会「卡住」或跳到无关区域。
- [ ] 弹窗开关前后焦点正确交接。
- [ ] 列表滚到底部，最后一项仍可获得焦点。
- [ ] 返回上级页面，焦点回到离开时的位置。

---

# 07. Navigation Interaction 交互规范

## 7.1 触摸端（Android 手机 / 平板）

| 操作 | 行为 |
| --- | --- |
| Tap | 进入或执行 |
| Long Press | 上下文操作（已用：长按删除） |
| Swipe | 按场景 |
| Pull to Refresh | 刷新列表 |
| Back | 返回上一级 |

触觉反馈（`HapticFeedback`）：点击 `selectionClick`，长按 / 失败 `mediumImpact`。

动效时长（`PROJECT`）：

| 类型 | 时长 |
| --- | ---: |
| Micro（缩放 / 颜色） | 120–140 ms |
| 容器变化 | 140–180 ms |
| 页面转场 | 250–350 ms |

## 7.2 Android TV 遥控器 `MANDATORY`

| 按键 | 行为 |
| --- | --- |
| Up / Down / Left / Right | 焦点移动 |
| OK / Enter | 激活（`ActivateIntent`） |
| Back | 返回 |
| Home | 系统桌面 |

- 每个操作必须可遥控完成。
- 不设置无法退出的页面。
- 主要功能尽量减少层级。

## 7.3 三端统一行为

以下业务逻辑三端一致，交互形式允许差异：

登录 / 档案选择 / 权限（家长 PIN）/ 数据加载 / 收藏 / 错误反馈 / 网络异常 / 计划生成。

---

# 08. Page Templates 页面规范

## 8.1 现有页面清单（`lib/screens/`）

| 分组 | 页面 |
| --- | --- |
| 儿童主流程 | `home_screen`（首页/今日计划）、`explore_screen`（探索）、`library_screen`（资源库）、`words_screen`（词句库）、`house_screen`（成长小屋）、`growth_screen`（成长详情）、`me_screen`（我的） |
| 学习 | `player_screen`（播放）、`course_screen`（课包）、`playlist_screen`（播单）、`collection_screen`（合集）、`film_zone_screen`（影视区）、`content_detail_screen`（详情） |
| 跟读与测评 | `speaking_screen`、`dubbing_screen`（配音）、`placement_screen`（测级）、`word_card_screen`、`word_game_screen` |
| 家长中心 | `parent_screens`、`parent_tabs_screens`、`parent_content_screens`、`parent_course_screens`、`parent_words_screens`、`parent_playlist_screens`、`parent_collection_screens`、`parent_settings_screens`、`report_share_card` |
| 其他 | `family_home_screen`、`profile_picker_screen`、`resource_library_screen`、`downloads_screen`、`learning_report_screen`、`tv_keyboard` |

## 8.2 页面状态覆盖 `MANDATORY`

每个主要页面必须覆盖：

| 状态 | 要求 |
| --- | --- |
| Loading | Skeleton 或显式 loading，不得白屏 |
| Success | 正常数据 |
| Empty | 有空状态插图 + 引导操作 |
| Error | 有原因文案 + 重试 |
| Offline | 本应用单机运行，无网络依赖，此项主要针对网络资源导入 |
| Unauthorized | 家长 PIN 拦截态 |

> 交付设计稿时**不得只提交 Success 状态**。

---

# 09. Internationalization 国际化 `FUTURE`

当前 UI 文案为**中文硬编码**，无 `intl` / `ARB` 接入。本章为规划，非当期验收项。

## 9.1 目标语言

| 语言 | Locale | 优先级 |
| --- | --- | --- |
| 简体中文 | `zh-CN` | P0（已是唯一语言） |
| 英语 | `en` | P1 |
| 繁体中文 | `zh-TW` | P2 |
| 日语 | `ja` | P2 |
| 韩语 | `ko` | P2 |
| 法语 | `fr` | P3 |
| 德语 | `de` | P3 |
| 西班牙语 | `es` | P3 |
| 阿拉伯语 | `ar`（RTL） | P3 |

## 9.2 要求 `FUTURE`

1. 文本不写死长度，按钮宽度随内容自适应。
2. 支持 RTL 布局（`Directionality` 全链路）。
3. 日期 / 数字本地化（当前 `dateLabel` / `durationLabel` 为中文本地实现，需重构）。
4. 重要文本不得烘焙进图片。
5. TV 端需做远距离长文本测试。

---

# 10. Accessibility 无障碍规范 `MANDATORY`

以 WCAG 2.2 AA 为目标：

| 项目 | 要求 |
| --- | --- |
| 正文对比度 | ≥ 4.5:1 |
| 大号文本对比度 | ≥ 3:1 |
| 颜色使用 | 不得仅靠颜色表达信息 |
| 文字缩放 | 支持，1.3× 不截断 |
| 触控目标 | ≥ 48×48 dp |
| 焦点可见性 | TV 必须有明确非颜色标识 |
| 图标 | 提供语义标签 |
| 动效 | 尊重减少动态效果 |
| 输入可达 | 触摸 / 遥控 / 键盘全部可达 |

补充：

- Android 手机 / 平板：TalkBack + 系统字号缩放。
- Android TV：TalkBack + D-pad。
- iOS（`FUTURE`）：VoiceOver + Dynamic Type。

> WCAG 2.2 的 24×24 CSS px Target Size 是 Web 标准，**不得**直接当成 Android dp 使用。本项目统一取 48dp。

---

# 11. Developer Handoff 开发交付规范

## 11.1 Token 单一来源 `MANDATORY`

| 层 | 文件 | 内容 |
| --- | --- | --- |
| 颜色 / 间距 / 圆角 / 字阶 | `theme.dart` | `AppColors`、`AppSpace`、`AppRadius`、`buildAppTheme()` |
| 响应式分档 | `responsive.dart` | `WindowSize`、`Breakpoints`、`Responsive` |
| 焦点 / 卡片 / 页面骨架 | `widgets.dart` | `TvFocus`、`TvNavigationScope`、`SoftCard`、`PageFrame` |

**新增 Token 的流程**：先加进上述文件 → 再回本文档对应章节登记 → 最后在页面中使用。禁止跳过前两步。

## 11.2 交付清单

每个组件必须提供：名称、用途、尺寸、padding、margin、字体与字重、颜色 Token、圆角、状态、交互行为、适配规则、特殊说明。

**禁止开发人员通过截图估算尺寸和颜色。**

---

# 12. 现有实现快照（V2.0 基线）

> 本章如实记录 2026-12-01 的代码状态，作为后续迭代的待办基线。

## 12.1 已满足

| 项 | 证据 |
| --- | --- |
| 统一颜色 Token | `AppColors`（15 个语义色 + CVD 验证图表色 + 5 级热力阶） |
| 统一间距 / 圆角 | `AppSpace`（6 档）、`AppRadius`（5 档） |
| 统一响应式分档 | `WindowSize` 5 档 + `Breakpoints` 4 个常量 |
| 手机 / 平板两栏与侧栏 | `useTwoPane` / `useSideNav`（≥ 840dp），已在首页、我的、家长端多页启用 |
| 内容宽度封顶 | `contentMaxWidth`（900 / 1200 / 1440） |
| TV 焦点环 | `TvFocus`：缩放 1.012 + 3dp 描边 + glow，120/140ms |
| TV 方向键导航 | `TvNavigationScope`：`DirectionalFocusAction` + `ReadingOrderTraversalPolicy` |
| TV 文字放大 | `TextScaler.linear(1.08)` |
| TV 专用输入 | `tv_keyboard.dart` 拼音首字母九宫格 |
| 四态渲染器 | `AsyncView<T>`：loading / error / empty / data，含 `hasData` 防闪烁 |
| 防重入 | `AsyncActionButton` + `BusyGuard` |
| 网络图三态 | `NetworkCover`：empty / loading / error 均有占位 |
| 触觉反馈 | 点击 `selectionClick` / 失败 `mediumImpact` |
| `flutter analyze` 0 error / 0 warning | 见 README 测试段 |

## 12.2 缺失 / 待办

| # | 缺口 | 影响 | 优先级 |
| --- | --- | --- | --- |
| 1 | **无深色主题** — 全项目零匹配 `darkTheme` / `ThemeMode` / `Brightness.dark` | 夜间使用刺眼；OLED 耗电 | P1 |
| 2 | **平板无主题维度** — `buildAppTheme(tv: bool)` 是二值 API | 平板上字号偏小、控件偏挤 | P1 |
| 3 | **无障碍几乎空白** — 全库仅 **1 处** `Semantics(`、1 处 `semanticLabel`；6 处裸 `GestureDetector` 无语义 | 视障用户无法使用；上架合规风险 | P1 |
| 4 | **硬编码颜色 50+ 处** — 与 3.2.5 色彩规则冲突（分类清单见 12.2.1） | 规范失效；主题化受阻 | P1 |
| 5 | **i18n 未接入** — 文案中文硬编码 | 无法出海 | P2 |
| 6 | **TV 安全区未显式约束** — 依赖 `SafeArea`，未按 48/27dp 声明 | 部分电视边缘过近 | P2 |
| 7 | **弹窗焦点交接未统一** — 无全局的「打开进弹窗 / 关闭回触发元素」保障 | TV 上易丢焦点 | P2 |
| 8 | **`showModalBottomSheet` 在 TV 上的策略未定义** — 12 处使用 | 遥控焦点进出风险 | P2 |
| 9 | **无「减少动态效果」适配** — 10+ 个 `AnimationController`，无 `MediaQuery.disableAnimations` 判断 | 前庭敏感用户不适 | P2 |
| 10 | **Skeleton 加载态未实现** — `LoadingView` 只有转圈 | 列表加载观感较差 | P3 |
| 11 | **无焦点死区自动化检测** | 依赖人工逐页走查 | P3 |
| 12 | **对比度无自动化校验** | 依赖人工 | P3 |

## 12.2.1 硬编码颜色分类（对应缺口 #4）

全库 `screens/` 扫出 50+ 处 `Color(0xFF...)`。**不是全部都要改**，分两类：

**A 类 — 应收回 Token（约 30 处）**

| 当前散落值 | 出现次数 | 建议 |
| --- | ---: | --- |
| `#B7791F` | 8 | 收进 `AppColors.dataGold`。**注意：与已有 `chartVideo` 完全同值**，应直接复用 |
| `#9A6A12` | 7 | 收进 `AppColors.inkGold` |
| `#4E7C6B` | 4 | 收进 `AppColors.inkMoss` |
| `#F2F7EA` / `#CFE0C3` | 5 | 收进 `mintSurface` / `mintBorder` |
| `#8A5410` / `#6B4710` / `#7A4A0E` | 6 | 三者亮度差异极小，合并为 1–2 个 Token |

**B 类 — 应允许硬编码（约 20 处，例外清单）**

| 场景 | 例子 | 理由 |
| --- | --- | --- |
| 播放器底色 | `Colors.black` | 视频区永远黑，不随主题 |
| 媒体遮罩渐变 | `transparent` → `#000000` | 为保字幕可读 |
| 沉浸式舞台 | `#1F352B` / `#2F5040` | 音频播放刻意逆主题 |
| 抽卡稀有度色 | `#FFB300` / `#7C6BD6` | 属于游戏内容语义，不是 UI 色 |
| 一次性庆祝动画 | `#FFE3A3` / `#FFC85C` | 徽章、抽卡专属 |
| 导出分享图 | `#FDF8EC` | 图片需固定浅色底，不能随主题变 |

## 12.3 明确不做（V2.0 范围外）

- iOS 实际开发。
- Web / 桌面端正式支持（`web/` 目录仅用于截图回归与 TV 模式模拟）。
- 后端与账号体系（本项目为单机运行）。

---

# 13. Quality Assurance 验收规范

## 13.1 Android 手机

- [ ] SafeArea 正确，内容不被状态栏 / 导航栏遮挡。
- [ ] 触控目标 ≥ 48dp。
- [ ] 文字缩放 1.3× 下无截断。
- [ ] 页面无硬编码颜色 / 私有断点。
- [ ] 返回行为符合系统习惯。
- [ ] TalkBack 可读全部关键控件。

## 13.2 Android 平板

- [ ] ≥ 840dp 使用侧边导航，无「一边侧栏一边底栏」。
- [ ] 两栏页面在 840–1599dp 下不塌成单列。
- [ ] 正文宽度不超过 `contentMaxWidth`。
- [ ] 横竖屏旋转后布局正确切换且不丢状态。
- [ ] 网格列数随档位正确递增。

## 13.3 Android TV

- [ ] 720p / 1080p / 4K 显示正常。
- [ ] 安全区 48dp / 27dp 内无关键内容。
- [ ] 全部交互可 D-pad 完成。
- [ ] 焦点态在浅色卡面上清晰可辨（缩放 + 描边 + glow 三重）。
- [ ] 无焦点死区（跑 6.4 清单）。
- [ ] 弹窗焦点交接正确。
- [ ] 3 米距离文字可读。
- [ ] 不依赖触摸 / 悬停。
- [ ] `tvMode` 开关状态已确认。

## 13.4 设计验收

- [ ] Token 全部来自 `theme.dart`，无字面量。
- [ ] 断点全部来自 `Responsive`，无私有阈值。
- [ ] 组件命名符合 `Component / Variant / State`。
- [ ] 每个页面覆盖 Loading / Empty / Error。
- [ ] 视觉效果与设计稿一致。

---

# 14. 版本管理

| 版本 | 内容 | 状态 |
| --- | --- | --- |
| V1.0 | iOS + Android TV 双端规范（与代码错位） | 已废弃 |
| **V2.0** | **重排为「手机 + 平板一等公民、TV 第二形态、iOS 预留」；Token 反向对齐 `theme.dart`；布局对齐 `responsive.dart`** | **当前** |
| V2.1 | 深色主题 + 平板主题维度 | 待办 |
| V2.2 | i18n / RTL | 待办 |
| V2.3 | TV 安全区显式约束 + 弹窗焦点交接统一 | 待办 |
| V2.4 | 焦点死区与对比度自动化检测 | 待办 |
| V3.0 | iOS 端（届时再补 Apple 平台细则） | 预留 |

所有变更必须记录：修改日期、修改人员、修改内容、影响组件、兼容性说明。

---

# 15. 参考链接

## Google / Android

1. Material Design 3 — https://m3.material.io/
2. Android TV Design — https://developer.android.com/design/ui/tv
3. TV Focus System — https://developer.android.com/design/ui/tv/guides/styles/focus-system
4. Navigation on TV — https://developer.android.com/design/ui/tv/guides/foundations/navigation-on-tv
5. Adaptive Layouts — https://developer.android.com/develop/ui/compose/layouts/adaptive
6. Flutter Adaptive — https://docs.flutter.dev/ui/adaptive-responsive

## Apple（`FUTURE`）

1. Human Interface Guidelines — https://developer.apple.com/design/human-interface-guidelines/

## 国际标准

1. WCAG 2.2 — https://www.w3.org/TR/WCAG22/
2. ISO 9241 — https://www.iso.org/

---

# 16. 执行优先级

1. **平台强制要求** — Android / Google 的平台规则与无障碍底线。
2. **国际通用标准** — WCAG 2.2 AA。
3. **项目统一规范** — 本文档定义的 Token、分档、组件、焦点系统。
4. **业务与视觉优化** — 按实际业务与用户反馈迭代。

---

**文档结论：**

本规范为 kidsEE / 小芽成长 UI Design System **V2.0**，覆盖 **Android 手机、Android 平板、Android TV** 三种终端形态，iOS 为结构预留。

权威优先级：**代码 > 文档**。`theme.dart` / `responsive.dart` 是 Token 与分档的唯一来源，本文档是其**说明书**而非**约束者**。发现不一致时，修文档，不要为文档重写主题层。

平台官方规范更新时，应重新审核受影响规则；不得将历史项目自定义参数永久视为平台标准。

**END OF DOCUMENT**
