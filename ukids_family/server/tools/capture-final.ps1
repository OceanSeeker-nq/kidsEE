# 最终版全页面截图：正确点击返回按钮 + 足够等待时间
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

function TapDesc($desc, $wait = 2500) {
  $x = GetXml
  $pat = 'content-desc="' + [regex]::Escape($desc) + '"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) { Write-Host "  MISS [$desc]"; return $false }
  $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
  $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
  Write-Host "  TAP [$desc] @ $cx,$cy"
  return $true
}

function TapContains($kw, $wait = 2500) {
  $x = GetXml
  $pat = 'content-desc="[^"]*' + [regex]::Escape($kw) + '[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) { Write-Host "  MISS [*$kw*]"; return $false }
  $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
  $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
  Write-Host "  TAP [*$kw*] @ $cx,$cy"
  return $true
}

# 返回：优先点「返回」按钮，再试系统返回
function GoBack {
  if (TapDesc '返回' 2200) { return }
  adb shell input keyevent 4 2>$null | Out-Null
  Start-Sleep -Milliseconds 1800
  Write-Host '  BACK key'
}

# ---------- 从这里开始 ----------
Write-Host '=== 重启到今日页 ==='
adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
Start-Sleep -Seconds 18

Write-Host '[01] 今日页'
Shot 'E01-home-today'

Write-Host '[02] 探索页'
if (TapDesc '探索' 4500) { Shot 'E02-explore' }
GoBack
Start-Sleep -Seconds 1

Write-Host '[03] 词句库'
if (TapContains '词句库' 6000) { Shot 'E03-words' }
GoBack
Start-Sleep -Seconds 1

Write-Host '[04] 头像菜单'
$x0 = GetXml
$am = [regex]::Match($x0, 'content-desc="[^"]*朵[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
if (-not $am.Success) {
  $am = [regex]::Match($x0, 'content-desc="🌼"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
}
if ($am.Success) {
  $cx = [int](([int]$am.Groups[1].Value + [int]$am.Groups[3].Value) / 2)
  $cy = [int](([int]$am.Groups[2].Value + [int]$am.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds 2200
  Write-Host "  TAP avatar @ $cx,$cy"
  Shot 'E04-profile-menu'

  Write-Host '[05] 成长页'
  if (TapDesc '成长' 4500) { Shot 'E05-growth' }
  GoBack
  Start-Sleep -Seconds 1

  Write-Host '[06] 我的页'
  $x1 = GetXml
  $am2 = [regex]::Match($x1, 'content-desc="[^"]*朵[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  if (-not $am2.Success) { $am2 = [regex]::Match($x1, 'content-desc="🌼"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"') }
  if ($am2.Success) {
    $cx2 = [int](([int]$am2.Groups[1].Value + [int]$am2.Groups[3].Value) / 2)
    $cy2 = [int](([int]$am2.Groups[2].Value + [int]$am2.Groups[4].Value) / 2)
    adb shell input tap $cx2 $cy2 2>$null | Out-Null
    Start-Sleep -Milliseconds 1800
    if (TapDesc '我的' 4500) { Shot 'E06-me' }
    GoBack
    Start-Sleep -Seconds 1
  }
}

Write-Host '[07] 家长中心'
if (TapDesc '家长' 4000) {
  Shot 'E07-parent-gate'
  adb shell input text '1234' 2>$null | Out-Null
  Start-Sleep -Milliseconds 1200
  Shot 'E08-parent-pin'
  adb shell input keyevent 111 2>$null | Out-Null
  Start-Sleep -Milliseconds 800
  TapContains '确认' 6000 | Out-Null
  Start-Sleep -Seconds 2
  Shot 'E09-parent-engage'

  Write-Host '[08] 家长四 Tab'
  if (TapDesc '拓展' 4000) { Shot 'E10-parent-grow' }
  if (TapDesc '攻略' 3500) { Shot 'E11-parent-guide' }
  if (TapDesc '我的' 3500) { Shot 'E12-parent-mine' }
  if (TapDesc '启蒙' 3500) { Shot 'E13-parent-engage2' }
}

Write-Host ''
Get-ChildItem $OUT -Filter 'E*.png' | Sort-Object Name | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,0)}} | Format-Table -AutoSize
