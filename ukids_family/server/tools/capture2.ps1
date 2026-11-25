# 全页面截图：基于 uiautomator 树坐标点精确点击
$ErrorActionPreference = 'Continue'
$PKG = 'com.family.sprout_family'
$ACT = 'com.family.sprout_family/.MainActivity'
$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
New-Item -ItemType Directory -Path $OUT -Force | Out-Null

function Shot($n) {
  adb shell screencap -p /sdcard/_s.png 2>$null | Out-Null
  adb pull /sdcard/_s.png "$OUT\$n.png" 2>$null | Out-Null
  Write-Host "  SHOT $n"
}

function GetXml {
  adb shell uiautomator dump /sdcard/_u.xml 2>$null | Out-Null
  return ((adb shell cat /sdcard/_u.xml 2>$null) -join '')
}

# 按 content-desc 精确点击中心
function TapDesc($desc, $wait = 2500) {
  $x = GetXml
  $pat = 'content-desc="' + [regex]::Escape($desc) + '"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) { Write-Host "  MISS: $desc"; return $false }
  $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
  $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
  Write-Host "  TAP $desc @ $cx,$cy"
  return $true
}

# 按前缀点击（desc 很长时用）
function TapDescPrefix($prefix, $wait = 2500) {
  $x = GetXml
  $pat = 'content-desc="' + [regex]::Escape($prefix) + '[^"]*"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) { Write-Host "  MISS: $prefix*"; return $false }
  $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
  $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
  Write-Host "  TAP $prefix* @ $cx,$cy"
  return $true
}

Write-Host '=== 从今日页开始 ==='
Shot 'A01-home-today'

Write-Host '=== 探索 ==='
if (TapDesc '探索' 3500) { Shot 'A02-explore' }

Write-Host '=== 词句库 ==='
if (TapDescPrefix '词句库' 3500) { Shot 'A03-words' }

Write-Host '=== 回今日 ==='
TapDesc '今日' 2000 | Out-Null

Write-Host '=== 头像菜单 ==='
$m = [regex]::Match((GetXml), 'clickable="true" content-desc="🌼"')
if (TapDescPrefix '🌼' 2000) {
  Shot 'A04-profile-menu'
  Write-Host '=== 成长 ==='
  if (TapDesc '成长' 3500) { Shot 'A05-growth' }
  TapDesc '今日' 2000 | Out-Null
  TapDescPrefix '🌼' 2000 | Out-Null
  Write-Host '=== 我的 ==='
  if (TapDesc '我的' 3500) { Shot 'A06-me' }
  TapDesc '今日' 2000 | Out-Null
}

Write-Host '=== 家长 ==='
if (TapDesc '家长' 3000) {
  Shot 'A07-parent-gate'
  adb shell input text '1234' 2>$null | Out-Null
  Start-Sleep -Milliseconds 900
  Shot 'A08-parent-gate-pin'
  adb shell input keyevent 111 2>$null | Out-Null
  Start-Sleep -Milliseconds 500
  if (TapDesc '确认' 5000) { Shot 'A09-parent-overview' }
  else { TapDescPrefix '确认' 5000 | Out-Null; Shot 'A09-parent-overview' }

  Write-Host '=== 家长四 Tab ==='
  if (TapDesc '拓展' 3000) { Shot 'A10-parent-grow' }
  if (TapDesc '攻略' 2500) { Shot 'A11-parent-guide' }
  if (TapDesc '我的' 2500) { Shot 'A12-parent-mine' }
  if (TapDesc '启蒙' 2500) { Shot 'A13-parent-home' }
}

Write-Host ''
Get-ChildItem $OUT -Filter 'A*.png' | Sort-Object Name | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,0)}} | Format-Table -AutoSize
