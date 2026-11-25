# 全页面截图 v5：每步后回到今日页（优先点返回箭头，其次点今日 Tab）
$ErrorActionPreference = 'Continue'
$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
New-Item -ItemType Directory -Path $OUT -Force | Out-Null
$TMP = "$env:TEMP\_ukids_ui.xml"

function Shot($n) {
  adb shell screencap -p /sdcard/_shot.png 2>$null | Out-Null
  adb pull /sdcard/_shot.png "$OUT\$n.png" 2>$null | Out-Null
  Write-Host "  SHOT $n"
}

function GetXml {
  adb shell uiautomator dump /sdcard/_u.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_u.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

function TapAt($cx, $cy, $wait = 2500) {
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
}

function TapDesc($desc, $wait = 2500) {
  $x = GetXml
  $pat = 'content-desc="' + [regex]::Escape($desc) + '"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) { Write-Host "  MISS [$desc]"; return $false }
  TapAt ([int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)) ([int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)) $wait
  Write-Host "  TAP [$desc]"
  return $true
}

function TapContains($kw, $wait = 2500) {
  $x = GetXml
  $pat = 'content-desc="[^"]*' + [regex]::Escape($kw) + '[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) { Write-Host "  MISS [*$kw*]"; return $false }
  TapAt ([int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)) ([int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)) $wait
  Write-Host "  TAP [*$kw*]"
  return $true
}

# 回到今日：先试返回箭头（左上角 60,180 区域），再试今日 Tab
function BackToToday {
  TapAt 60 180 1800
  $x = GetXml
  if ($x.Contains('今日') -and $x.Contains('探索')) {
    Write-Host '  -> back to today (arrow)'
    return
  }
  # 还在子页，再退一次
  TapAt 60 180 1500
  $x = GetXml
  if ($x.Contains('今日')) { Write-Host '  -> today again' ; return }
  # 试点今日 Tab
  TapAt 180 2248 1800
  Write-Host '  -> tap today tab'
}

Write-Host '[1] 今日'
Shot 'D01-home-today'

Write-Host '[2] 探索'
if (TapDesc '探索' 4000) { Shot 'D02-explore' }
BackToToday

Write-Host '[3] 词句库'
if (TapContains '词句库' 4000) { Shot 'D03-words' }
BackToToday

Write-Host '[4] 头像菜单'
if (TapContains '朵' 2000) {
  Shot 'D04-profile-menu'
  Write-Host '[5] 成长'
  if (TapDesc '成长' 4000) { Shot 'D05-growth' }
  BackToToday
  if (TapContains '朵' 2000) {
    Write-Host '[6] 我的'
    if (TapDesc '我的' 4000) { Shot 'D06-me' }
    BackToToday
  }
}

Write-Host '[7] 家长中心'
if (TapDesc '家长' 3500) {
  Shot 'D07-parent-gate'
  adb shell input text '1234' 2>$null | Out-Null
  Start-Sleep -Milliseconds 1000
  Shot 'D08-parent-pin'
  adb shell input keyevent 111 2>$null | Out-Null
  Start-Sleep -Milliseconds 700
  TapContains '确认' 5000 | Out-Null
  Start-Sleep -Seconds 2
  Shot 'D09-parent-overview'
  Write-Host '[8] 家长 Tab'
  if (TapDesc '拓展' 3500) { Shot 'D10-parent-grow' }
  if (TapDesc '攻略' 3000) { Shot 'D11-parent-guide' }
  if (TapDesc '我的' 3000) { Shot 'D12-parent-mine' }
  if (TapDesc '启蒙' 3000) { Shot 'D13-parent-engage' }
}

Write-Host ''
Get-ChildItem $OUT -Filter 'D*.png' | Sort-Object Name | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,0)}} | Format-Table -AutoSize
