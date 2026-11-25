# 全页面截图 v4：adb pull 读 XML（避免编码损坏）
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
  if (-not $m.Success) {
    $pat2 = 'text="' + [regex]::Escape($desc) + '"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
    $m = [regex]::Match($x, $pat2)
  }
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

Write-Host '=== 1. 今日 ==='
Shot 'C01-home-today'

Write-Host '=== 2. 探索 ==='
if (TapDesc '探索' 4000) { Shot 'C02-explore' }

Write-Host '=== 3. 词句库 ==='
if (TapContains '词句库' 4000) { Shot 'C03-words' }

Write-Host '=== 4. 回今日 ==='
TapDesc '今日' 2500 | Out-Null

Write-Host '=== 5. 头像菜单 ==='
if (TapContains '🌼' 2500) {
  Shot 'C04-profile-menu'
  Write-Host '=== 6. 成长 ==='
  if (TapDesc '成长' 4000) { Shot 'C05-growth' }
  TapDesc '今日' 2500 | Out-Null
  if (TapContains '🌼' 2500) {
    Write-Host '=== 7. 我的 ==='
    if (TapDesc '我的' 4000) { Shot 'C06-me' }
    TapDesc '今日' 2500 | Out-Null
  }
}

Write-Host '=== 8. 家长中心 ==='
if (TapDesc '家长' 3500) {
  Shot 'C07-parent-gate'
  adb shell input text '1234' 2>$null | Out-Null
  Start-Sleep -Milliseconds 1000
  Shot 'C08-parent-pin'
  adb shell input keyevent 111 2>$null | Out-Null
  Start-Sleep -Milliseconds 600
  if (TapContains '确认' 5000) { }
  elseif (TapContains '进入' 5000) { }
  else { TapContains '验证' 5000 | Out-Null }
  Start-Sleep -Seconds 3
  Shot 'C09-parent-overview'

  Write-Host '=== 9. 家长四 Tab ==='
  if (TapDesc '拓展' 3500) { Shot 'C10-parent-grow' }
  if (TapDesc '攻略' 3000) { Shot 'C11-parent-guide' }
  if (TapDesc '我的' 3000) { Shot 'C12-parent-mine' }
  if (TapDesc '启蒙' 3000) { Shot 'C13-parent-engage' }
}

Write-Host ''
Get-ChildItem $OUT -Filter 'C*.png' | Sort-Object Name | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,0)}} | Format-Table -AutoSize
