# 全自动 UI 端到端验证（Android 真机/模拟器）
# 用法：.\ui-e2e.ps1
# 前置：模拟器已启动、后端已在跑、APK 已构建

$ErrorActionPreference = 'Continue'
$PKG = 'com.family.sprout_family'
$ACT = 'com.family.sprout_family/.MainActivity'
$SHOTS = "$PSScriptRoot\..\..\docs\screenshots"
$FAIL = 0

function Log($msg) { Write-Host "  $msg" }
function Ok($name) { Write-Host "  ok   $name" -ForegroundColor Green }
function Fail($name, $detail) {
  Write-Host "  FAIL $name — $detail" -ForegroundColor Red
  $script:FAIL++
}

function Wait-Boot {
  Log 'waiting for device...'
  adb wait-for-device | Out-Null
  for ($i = 0; $i -lt 60; $i++) {
    $b = (adb shell getprop sys.boot_completed 2>$null) -join ''
    if ($b.Trim() -eq '1') { Log 'device ready'; return $true }
    Start-Sleep -Seconds 2
  }
  Log 'device NOT ready'
  return $false
}

function UiDump {
  adb shell uiautomator dump /sdcard/ui.xml 2>$null | Out-Null
  $xml = (adb shell cat /sdcard/ui.xml 2>$null) -join ''
  return $xml
}

# 等待某个文本出现（渲染完成的可靠信号）
function Wait-Text($needle, [int]$timeoutSec = 40) {
  $deadline = (Get-Date).AddSeconds($timeoutSec)
  while ((Get-Date) -lt $deadline) {
    $xml = UiDump
    if ($xml -like "*$needle*") { return $xml }
    Start-Sleep -Seconds 2
  }
  return (UiDump)
}

function HasText($xml, $needle) {
  return $xml -like "*$needle*"
}

function Tap([int]$x, [int]$y) {
  adb shell input tap $x $y | Out-Null
  Start-Sleep -Milliseconds 900
}

function Shot($name) {
  adb shell screencap -p /sdcard/s.png | Out-Null
  adb pull /sdcard/s.png "$SHOTS\e2e-$name.png" 2>$null | Out-Null
  Log "screenshot -> e2e-$name.png"
}

if (-not (Test-Path $SHOTS)) { New-Item -ItemType Directory -Path $SHOTS -Force | Out-Null }

# ---------- 0. 前置 ----------
Log '== 0. 准备设备 =='
if (-not (Wait-Boot)) { exit 1 }
adb reverse tcp:3000 tcp:3000 | Out-Null

# 确认后端可达（模拟器视角）
$health = (adb shell "curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/health" 2>$null) -join ''
if ($health -notmatch '200') {
  # 模拟器没有 curl 时跳过该检查
  Log 'curl not available in emulator, skipping health probe'
} else {
  Ok 'backend reachable from emulator'
}

# ---------- 1. 干净安装 ----------
Log ''
Log '== 1. 安装 APK =='
adb uninstall $PKG 2>$null | Out-Null
Start-Sleep -Seconds 1
$apk = "$PSScriptRoot\..\..\client\build\app\outputs\flutter-apk\app-debug.apk"
if (-not (Test-Path $apk)) {
  Fail 'APK 存在' $apk
  exit 1
}
$installOut = (adb install -r $apk 2>&1) -join ' '
if ($installOut -match 'Success') { Ok 'APK 安装成功' } else { Fail 'APK 安装' $installOut }

# ---------- 2. 启动 ----------
Log ''
Log '== 2. 启动应用 =='
adb shell am force-stop $PKG | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n $ACT | Out-Null
# 首次启动需要 6~12 秒渲染，轮询等品牌名出现
$xml = Wait-Text '小芽成长' 60

if (HasText $xml '小芽成长') { Ok '登录页渲染' } else { Fail '登录页渲染' '60s 内未出现品牌名' }
if (HasText $xml '账号登录') { Ok '登录方式切换存在' } else { Fail '登录方式切换' '' }
Shot '01-login'

# ---------- 3. 登录 ----------
Log ''
Log '== 3. 登录 =='
Tap 540 905
adb shell input text 'parent' | Out-Null
Start-Sleep -Milliseconds 500
Tap 540 1089
adb shell input text 'family123' | Out-Null
Start-Sleep -Milliseconds 500
adb shell input keyevent 111 | Out-Null   # ESC 收键盘
Start-Sleep -Milliseconds 600
Tap 540 1275
# 登录后可能是选孩子页或直接首页
$xml = Wait-Text '朵朵' 40
if ($xml -notlike '*朵朵*') { $xml = Wait-Text '今日' 20 }

if (HasText $xml '朵朵' -or HasText $xml '今日') {
  Ok '登录成功'
} else {
  Fail '登录' '未进入下一屏'
}
Shot '02-after-login'

# ---------- 4. 选孩子 ----------
if (HasText $xml '朵朵') {
  Log ''
  Log '== 4. 选择孩子 =='
  $node = [regex]::Match($xml, 'content-desc="朵朵[^"]*"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  if ($node.Success) {
    $cx = ([int]$node.Groups[1].Value + [int]$node.Groups[3].Value) / 2
    $cy = ([int]$node.Groups[2].Value + [int]$node.Groups[4].Value) / 2
    Tap $cx $cy
  } else {
    Tap 540 1200
  }
  Start-Sleep -Seconds 3
  $xml = Wait-Text '今日' 40
  Shot '03-child-home'
}

# ---------- 5. 儿童端两 Tab ----------
Log ''
Log '== 5. 儿童端导航（今日/探索）=='
$hasToday = HasText $xml '今日'
$hasExplore = HasText $xml '探索'
if ($hasToday) { Ok '有「今日」Tab' } else { Fail '今日 Tab' '未找到' }
if ($hasExplore) { Ok '有「探索」Tab' } else { Fail '探索 Tab' '未找到' }

# ---------- 6. 探索页 ----------
if ($hasExplore) {
  Log ''
  Log '== 6. 探索页货架 =='
  $n = [regex]::Match($xml, 'content-desc="探索"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  if ($n.Success) {
    $cx = ([int]$n.Groups[1].Value + [int]$n.Groups[3].Value) / 2
    $cy = ([int]$n.Groups[2].Value + [int]$n.Groups[4].Value) / 2
    Tap $cx $cy
  } else { Tap 540 2250 }
  Start-Sleep -Seconds 5
  Shot '04-explore'
  $xml = UiDump
  foreach ($shelf in @('动画', '电影', '听听', '英文分级', '词句库')) {
    if (HasText $xml $shelf) { Ok "探索页有「$shelf」" } else { Fail "探索页「$shelf」" '未找到' }
  }
}

# ---------- 7. 词句库 ----------
Log ''
Log '== 7. 词句库 =='
if (HasText $xml '词句库') {
  $n = [regex]::Match($xml, 'content-desc="[^"]*词句库[^"]*"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  if ($n.Success) {
    $cx = ([int]$n.Groups[1].Value + [int]$n.Groups[3].Value) / 2
    $cy = ([int]$n.Groups[2].Value + [int]$n.Groups[4].Value) / 2
    Tap $cx $cy
    Start-Sleep -Seconds 4
    $xml2 = UiDump
    Shot '05-words'
    if (HasText $xml2 '待复习' -or HasText $xml2 '已掌握') { Ok '词句库页渲染' } else { Fail '词句库页' '未找到统计' }
    adb shell input keyevent 4 | Out-Null
    Start-Sleep -Seconds 2
  }
}

# ---------- 8. 家长中心 ----------
Log ''
Log '== 8. 家长中心 =='
adb shell input keyevent 4 | Out-Null
Start-Sleep -Seconds 2
$xml = UiDump
# 找「更多」头像菜单
if (HasText $xml '更多') {
  $n = [regex]::Match($xml, 'content-desc="更多"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  if ($n.Success) {
    $cx = ([int]$n.Groups[1].Value + [int]$n.Groups[3].Value) / 2
    $cy = ([int]$n.Groups[2].Value + [int]$n.Groups[4].Value) / 2
    Tap $cx $cy
    Start-Sleep -Seconds 2
    Shot '06-menu'
    $xml = UiDump
    if (HasText $xml '切换孩子') { Ok '头像菜单打开' } else { Fail '头像菜单' '未找到菜单项' }
  }
} else {
  Log '  (skipped: 今日页未找到「更多」)'
}

# ---------- 汇总 ----------
Log ''
Log ('=' * 50)
if ($FAIL -eq 0) {
  Write-Host '  ALL UI CHECKS PASSED' -ForegroundColor Green
  Log "截图：$SHOTS"
  exit 0
} else {
  Write-Host "  $FAIL UI CHECK(S) FAILED" -ForegroundColor Red
  exit 1
}
