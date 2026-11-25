# 全页面截图 v3：用 adb exec-out 避免中文编码损坏
$ErrorActionPreference = 'Continue'
$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
New-Item -ItemType Directory -Path $OUT -Force | Out-Null

function Shot($n) {
  adb shell screencap -p /sdcard/_s.png 2>$null | Out-Null
  adb pull /sdcard/_s.png "$OUT\$n.png" 2>$null | Out-Null
  Write-Host "  SHOT $n"
}

# 用 exec-out 拿原始字节，按 UTF8 解码
function GetXml {
  adb shell uiautomator dump /sdcard/_u.xml 2>$null | Out-Null
  $tmp = "$env:TEMP\_u.xml"
  adb exec-out cat /sdcard/_u.xml > $tmp 2>$null
  if (Test-Path $tmp) {
    return [System.IO.File]::ReadAllText($tmp, [System.Text.Encoding]::UTF8)
  }
  return ''
}

function TapDescExact($desc, $wait = 2500) {
  $x = GetXml
  if ($x.Length -lt 100) { Write-Host "  EMPTY XML"; return $false }
  $pat = 'content-desc="' + [regex]::Escape($desc) + '"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) { Write-Host "  MISS: $desc"; return $false }
  $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
  $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
  Write-Host "  TAP '$desc' @ $cx,$cy"
  return $true
}

Write-Host '=== XML 探测 ==='
$x = GetXml
Write-Host "  xml len = $($x.Length)"

foreach ($k in @('今日','探索','家长','词句库','成长','我的')) {
  if ($x.Contains($k)) { Write-Host "  HAS $k" }
}

Shot 'B01-home-today'

Write-Host '=== 探索 ==='
if (TapDescExact '探索' 3500) { Shot 'B02-explore' }

Write-Host '=== 词句库 ==='
$m = [regex]::Match((GetXml), 'content-desc="词句库')
if ($m.Success) {
  # 取含"词句库"的节点坐标
  $x2 = GetXml
  $mm = [regex]::Match($x2, 'content-desc="词句库[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  if ($mm.Success) {
    $cx = [int](([int]$mm.Groups[1].Value + [int]$mm.Groups[3].Value) / 2)
    $cy = [int](([int]$mm.Groups[2].Value + [int]$mm.Groups[4].Value) / 2)
    adb shell input tap $cx $cy 2>$null | Out-Null
    Start-Sleep -Milliseconds 3500
    Write-Host "  TAP 词句库 @ $cx,$cy"
    Shot 'B03-words'
  }
}

Write-Host '=== 回今日 ==='
TapDescExact '今日' 2000 | Out-Null

Write-Host '=== 头像菜单 ==='
$x3 = GetXml
$am = [regex]::Match($x3, 'clickable="true" content-desc="🌼"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
if (-not $am.Success) {
  $am = [regex]::Match($x3, 'content-desc="🌼"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
}
if ($am.Success) {
  $cx = [int](([int]$am.Groups[1].Value + [int]$am.Groups[3].Value) / 2)
  $cy = [int](([int]$am.Groups[2].Value + [int]$am.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds 2000
  Write-Host "  TAP avatar @ $cx,$cy"
  Shot 'B04-profile-menu'
  Write-Host '=== 成长 ==='
  if (TapDescExact '成长' 3500) { Shot 'B05-growth' }
  TapDescExact '今日' 2000 | Out-Null
  # 再次打开菜单 → 我的
  $x4 = GetXml
  $am2 = [regex]::Match($x4, 'content-desc="🌼"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  if ($am2.Success) {
    $cx2 = [int](([int]$am2.Groups[1].Value + [int]$am2.Groups[3].Value) / 2)
    $cy2 = [int](([int]$am2.Groups[2].Value + [int]$am2.Groups[4].Value) / 2)
    adb shell input tap $cx2 $cy2 2>$null | Out-Null
    Start-Sleep -Milliseconds 1500
    Write-Host '=== 我的 ==='
    if (TapDescExact '我的' 3500) { Shot 'B06-me' }
    TapDescExact '今日' 2000 | Out-Null
  }
}

Write-Host '=== 家长 ==='
if (TapDescExact '家长' 3000) {
  Shot 'B07-parent-gate'
  adb shell input text '1234' 2>$null | Out-Null
  Start-Sleep -Milliseconds 900
  Shot 'B08-parent-pin'
  adb shell input keyevent 111 2>$null | Out-Null
  Start-Sleep -Milliseconds 600
  $xp = GetXml
  $cm = [regex]::Match($xp, 'content-desc="确认[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  if ($cm.Success) {
    $cx3 = [int](([int]$cm.Groups[1].Value + [int]$cm.Groups[3].Value) / 2)
    $cy3 = [int](([int]$cm.Groups[2].Value + [int]$cm.Groups[4].Value) / 2)
    adb shell input tap $cx3 $cy3 2>$null | Out-Null
    Start-Sleep -Milliseconds 5000
    Write-Host "  TAP 确认 @ $cx3,$cy3"
  }
  Shot 'B09-parent-overview'
  if (TapDescExact '拓展' 3000) { Shot 'B10-parent-grow' }
  if (TapDescExact '攻略' 2500) { Shot 'B11-parent-guide' }
  if (TapDescExact '我的' 2500) { Shot 'B12-parent-mine' }
  if (TapDescExact '启蒙' 2500) { Shot 'B13-parent-home' }
}

Write-Host ''
Get-ChildItem $OUT -Filter 'B*.png' | Sort-Object Name | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,0)}} | Format-Table -AutoSize
