# 交接文档 · 儿童模式像素级还原

> **用途**：明天新开一个会话时，把这份文档喂给 AI，让它立刻知道上下文、目标、和该怎么做。
> **写在**：2026-11-30
> **核心目标**：插上 USB，用 ADB 截原版 App 的真实截图，然后按截图把 Flutter 版改到像素级一致。

---

## 一、一句话背景

`C:/Users/whyli/Desktop/ukids` 是一个 **Flutter** 项目（`kidsee/client`），
正在复刻「小小优趣 / UKids 6.0.4」的**儿童模式** UI。
前几轮已经按**反编译出来的布局 XML** 改了一版，但**始终没有原版真机截图**，
所以做不到真正的像素级还原。明天的任务就是**补上这一步**。

---

## 二、明天的第一件事（按顺序做）

### 步骤 1：确认设备连上

```powershell
D:\Android\Sdk\platform-tools\adb.exe devices -l
```

- 如果列表为空 → 手机上要开「开发者选项 → USB 调试」，插线后手机会弹授权框，点允许
- 如果显示 `unauthorized` → 在手机上重新确认授权
- 如果显示 `device` → OK，继续

### 步骤 2：装原版 APK

```powershell
D:\Android\Sdk\platform-tools\adb.exe install -r "C:\Users\whyli\Desktop\ukids\archive\releases\UKidsVideo-mobile.apk"
```

> ⚠️ **重要提醒**：这个 APK 只有 `arm64-v8a` / `armeabi-v7a` 库。
> 之前的 `Pixel6_API33` 模拟器是 x86_64，**装不上**。
> 但现在要插的是**真机**（ARM），所以能装。
> 如果真机也报 `INSTALL_FAILED_NO_MATCHING_ABIS`，说明插的是台 x86 设备，需要换真机。

### 步骤 3：启动原版 App

```powershell
D:\Android\Sdk\platform-tools\adb.exe shell am start -n com.ukids.client.phone/.activity.splash.SplashActivity
```

原版包名：`com.ukids.client.phone`
儿童模式主页 Activity：`com.ukids.client.phone.activity.home.NewChildHomeActivity`

### 步骤 4：**截原版儿童模式的图**（本次最关键）

原版需要**登录 + 会员**才能看到真实内容。如果登录不了，能截到多少算多少：

```powershell
# 建截图目录
$out = "C:\Users\whyli\Desktop\ukids\_original_screenshots"
New-Item -ItemType Directory -Path $out -Force | Out-Null

# 截图命令
D:\Android\Sdk\platform-tools\adb.exe exec-out screencap -p > "$out\today.png"
```

**需要截的页面**（按优先级）：

| # | 页面 | 说明 |
|---|---|---|
| 1 | **今日页** | `NewChildHomeActivity`，最重要 |
| 2 | **探索页** | 点顶部第二个 Tab |
| 3 | 今日页横滑后的状态 | 滑动卡片后再截一张 |
| 4 | 加载中状态 | 冷启动时抓 |
| 5 | 卡片点击后的详情 | 如果能看到 |

**辅助手段**：如果 `adb shell` 拿不到 UI 树，用 `uiautomator dump`：

```powershell
D:\Android\Sdk\platform-tools\adb.exe shell uiautomator dump /sdcard/ui.xml
D:\Android\Sdk\platform-tools\adb.exe pull /sdcard/ui.xml "$out\ui.xml"
```

---

## 三、关键路径速查

| 用途 | 路径 |
|---|---|
| **项目根** | `C:/Users/whyli/Desktop/ukids` |
| **Flutter 代码** | `kidsee/client/lib/` |
| **ADB** | `D:\Android\Sdk\platform-tools\adb.exe` |
| **aapt**（查 APK 信息） | `D:\Android\Sdk\build-tools\36.0.0\aapt.exe` |
| **原版 APK** | `archive/releases/UKidsVideo-mobile.apk` (221.7 MB) |
| **原版布局 XML** | `archive/reverse-engineering/ukids_analysis/decoded_mobile/res/layout/` |
| **原版颜色** | `.../res/values/colors.xml` |
| **原版尺寸** | `.../res/values/dimens.xml` |
| **原版图标素材** | `.../res/drawable-xxhdpi/`（2083 个） |
| **原版 Lottie** | `archive/reverse-engineering/ukids_analysis/mobile/assets/` |
| **我们已用的素材** | `kidsee/client/assets/ukids/`（42 个） |
| **已验证的 APK** | `_apk_share/kidsee-landscape.apk` (64.8 MB) |

---

## 四、当前代码状态

### 已完成（按 XML 硬规格）

| 文件 | 作用 |
|---|---|
| `lib/ukids_child_theme.dart` | 所有 Token，每个值标注 XML 出处 |
| `lib/widgets/today_plan_mosaic.dart` | 今日卡片（白字压封面 + `#F1EDE5` 阴影层 + 215:200） |
| `lib/widgets/child_home_top_bar.dart` | 顶部栏（居中胶囊 Tab 260×50/圆角31） |
| `lib/widgets/child_shelf.dart` | 探索页货架 |
| `lib/widgets/ukids_assets.dart` | 素材路径集中管理 |
| `lib/widgets/ukids_loading.dart` | 原版 Lottie 加载 + 空态 |
| `lib/responsive.dart` | 新增 `shortestSide` / `isPhoneDevice` |
| `lib/main.dart` | 儿童模式**强制横屏** |

### 现有验证状态

```
flutter analyze lib   →   0 error / 0 warning
flutter test          →   383 个测试全部通过
```

### ⚠️ 代码**还没提交 git**

```
 M kidsee/client/lib/main.dart
 M kidsee/client/lib/responsive.dart
 M kidsee/client/lib/screens/explore_screen.dart
 M kidsee/client/lib/screens/home_screen.dart
 M kidsee/client/pubspec.lock
 M kidsee/client/pubspec.yaml
 M kidsee/client/test/interaction/navigation_test.dart
?? kidsee/client/assets/ukids/
?? kidsee/client/lib/ukids_child_theme.dart
?? kidsee/client/lib/widgets/
?? kidsee/client/test_shots/child_mode_shot_test.dart
?? kidsee/client/test_shots/p1_real_data_shot_test.dart
?? kidsee/docs/screenshots/
?? kidsee/testdata/p1/
```

> 明天拿到截图后再考虑要不要提交（可能还要大改）。

---

## 五、已知的原版规格（已从 XML 提取，可信）

这些是**已经确定**的，改代码时直接照用：

### 配色（`values/colors.xml`）

| 用途 | 值 |
|---|---|
| 全局底色 | `#FFFBF4` |
| 主文字 | `#231815` |
| 副标题 | `#999999` |
| 卡片阴影层 | `#F1EDE5` |
| 剧集名（80% 白） | `#CCFFFCF7` |
| 品牌橙 | `#FF5000` |
| Tab 选中底 | `#F8F4ED` |
| Tab 未选中字 | `#706A6A` |
| 完成遮罩 | `#80000000` |

### 尺寸（`values/dimens.xml`）

| Token | 值 |
|---|---|
| `child_home_text_size` | 18sp（卡片「成长计划」标题） |
| `child_home_text_title_size` | 14sp（IP 名） |
| `child_home_text_sub_title_size` | 12sp（剧集名） |
| `child_home_text_label` | 10sp（角标） |
| `child_home_horizontal` | 34dp |
| `child_home_horizontal_36` | 36dp（探索卡封面内缩） |
| `sw_36dp` | 36dp（Tab 图标） |
| `sw_21dp` / `sw_2dp` | Tab 图标左右边距 |
| 卡片圆角 | 16dp |
| 封面圆角 | 12dp |
| 胶囊圆角 | 31dp |

### 结构（`layout/*.xml`）

**顶部栏** `activity_new_children_home_layout.xml`：
- 白色胶囊 260×50dp，圆角 31，居中
- 左：头像 40dp + 姓名 14sp + Level 胶囊 10sp
- 右：搜索 46dp + 家长 46dp（各带 12sp 文字）

**今日卡片** `item_child_home_today_item_layout.xml`：
- 比例 `W,215:200`
- `#F1EDE5` 阴影层（底部露 10dp）
- 白卡圆角 16
- 文字**全是白色**，压在内容上
- 标题区左右 20dp / 上 16dp
- 封面左右 20dp / 上下 8dp，圆角 12
- 内容区左右 20dp / 下 8dp

**页面结构**：
- 今日页 `fragment_child_home_today_layout.xml` = 上下两个 RecyclerView
- 探索页 `fragment_child_home_explore_layout.xml` = 两个横滑 RV + 底部 48dp 横滑菜单

**方向**（AndroidManifest）：
- `NewChildHomeActivity` → `sensorLandscape`（强制横屏）
- `ParentClientHomeActivity` → `portrait`（竖屏）

---

## 六、明天该做什么（建议流程）

```
1. adb devices                     → 确认设备
2. 装原版 APK                       → 截图
3. 截图存到 _original_screenshots/ → 一批 PNG
4. 【关键】逐张对比：
   - 原版截图 vs 我们跑出来的截图
   - 列出所有不一致（间距/字号/颜色/比例/圆角/图标）
5. 按差异清单改代码
6. 改完重新截图对比，直到一致
```

### 对比时用我们自己的截图

```powershell
cd "C:\Users\whyli\Desktop\ukids\kidsee\client"
# 装我们自己的包
D:\Android\Sdk\platform-tools\adb.exe install -r "..\..\_apk_share\kidsee-landscape.apk"
# 启动
D:\Android\Sdk\platform-tools\adb.exe shell monkey -p com.kidsee.app -c android.intent.category.LAUNCHER 1
# 截图
D:\Android\Sdk\platform-tools\adb.exe exec-out screencap -p > "C:\Users\whyli\Desktop\ukids\_screenshots\ours.png"
```

---

## 七、如果原版登录不了怎么办

原版需要**账号 + 会员**。如果截不到真实内容界面，退而求其次：

1. **截登录页/引导页** —— 仍有参考价值（配色、按钮、字体）
2. **截顶部栏 + Tab** —— 即使内容区是空的，导航区的样式也能截到
3. **从 drawable 里找成品图** —— `decoded_mobile/res/drawable-xxhdpi/` 里有
   2000+ 张图，可能包含**整屏设计稿**（搜 `guide`、`banner`、`bg_`）
4. **网上搜截图** —— 应用商店截图、评测文章配图

---

## 八、重要约束（用户明确要求过）

1. **不要主动启动公网服务**（cloudflared / http.server）。
   只有用户明确说「开公网」时才开。
2. 用户是**家庭自用**，debug 签名，**不用担心版权**。
3. UI 和交互要**像素级还原**，不是创新。

---

## 九、相关文档

| 文档 | 位置 |
|---|---|
| 设计规范（我们自己定的） | `design.md`、`ui-design-system.md` |
| 上一轮 walkthrough | 会话 artifact（含完整对照表） |
| 原版功能分析报告 | `archive/reverse-engineering/ukids_analysis/小小优趣_双端功能分析报告.md` |
| APK 资源深挖报告 | `archive/reverse-engineering/ukids_analysis/out/ASSET_DIG_REPORT.md` |

---

## 十、明天的会话开场白（直接复制给 AI）

```
读一下 C:\Users\whyli\Desktop\ukids\HANDOFF-明日ADB截图还原.md

我要复刻小小优趣的儿童模式 UI，做到像素级一致。
现在手机已经插上 USB 了，你可以用 ADB 截图。

先确认设备连上，然后把原版 APP 装上去截图，
再跟我们自己的版本逐张对比，列出差异，然后改代码。
```

---

**祝顺利。有截图之后，这件事才真正可做。**
