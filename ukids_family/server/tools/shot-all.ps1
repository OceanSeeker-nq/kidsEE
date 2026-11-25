# 全页面真机截图（重启 → 逐页点击 → 截图）
$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
New-Item -ItemType Directory -Path $OUT -Force | Out-Null
$TMP = "$env:TEMP\_shot_ui.xml"

function GetXml {
  adb shell uiautomator dump /sdcard/_s.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_s.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

function Shot($n) {
  adb shell screencap -p /sdcard/_p.png 2>$null | Out-Null
  adb pull /sdcard/_p.png "$OUT\$n.png" 2>$null | Out-Null
  $kb = [math]::Round((Get-Item "$OUT\$n.png").Length / 1KB, 0)
  Write-Host "  SHOT $n (${kb}KB)"
}

function TapDesc($desc, $wait = 2800) {
  $x = GetXml
  $pat = 'content-desc="' + [regex]::Escape($desc) + '"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) {
    $pat2 = 'content-desc="[^"]*' + [regex]::Escape($desc) + '[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
    $m = [regex]::Match($x, $pat2)
  }
  if (-not $m.Success) { Write-Host "  MISS [$desc]"; return $false }
  $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
  $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
  return $true
}

function TapXY($x, $y, $wait = 2500) {
  adb shell input tap $x $y 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
}

function Restart {
  adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
  Start-Sleep -Seconds 2
  adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
  Start-Sleep -Seconds 16
}

# ---------- 1. 今日 ----------
Restart
Write-Host '[1] 今日'
Shot 'S01-home'

# ---------- 2. 探索 ----------
Write-Host '[2] 探索'
TapDesc '探索' 4000 | Out-Null
Shot 'S02-explore'

# ---------- 3. 词句库 ----------
Write-Host '[3] 词句库'
TapDesc '词句库' 5000 | Out-Null
Shot 'S03-words'

# ---------- 4. 成长小屋（从我的页进） ----------
Restart
Write-Host '[4] 我的页'
TapXY 118 250 2000
TapDesc '我的' 3500 | Out-Null
Shot 'S04-me'

Write-Host '[5] 成长小屋'
TapDesc '成长小屋' 4000 | Out-Null
Shot 'S05-house'

# ---------- 6. 启蒙报告 ----------
Restart
TapXY 118 250 2000
TapDesc '我的' 3500 | Out-Null
Write-Host '[6] 启蒙报告'
TapDesc '启蒙报告' 4000 | Out-Null
Shot 'S06-learning-report'

# ---------- 7. 成长页（级别地图） ----------
Restart
TapXY 118 250 2000
Write-Host '[7] 成长页'
TapDesc '成长' 4000 | Out-Null
Shot 'S07-growth'

# ---------- 8. 家长中心 ----------
Restart
Write-Host '[8] 家长验证'
TapDesc '家长' 3500 | Out-Null
Shot 'S08-parent-gate'
adb shell input text '1234' 2>$null | Out-Null
Start-Sleep -Milliseconds 1000
adb shell input keyevent 111 2>$null | Out-Null
Start-Sleep -Milliseconds 700
TapDesc '确认' 6000 | Out-Null
Start-Sleep -Seconds 2
Shot 'S09-parent-engage'

Write-Host '[9] 家长四 Tab'
TapDesc '拓展' 3500 | Out-Null
Shot 'S10-parent-grow'
TapDesc '攻略' 3000 | Out-Null
Shot 'S11-parent-guide'
TapDesc '我的' 3000 | Out-Null
Shot 'S12-parent-mine'

Write-Host ''
Get-ChildItem $OUT -Filter 'S*.png' | Sort-Object Name | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,0)}} | Format-Table -AutoSize
