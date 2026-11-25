# 家长中心截图（PIN 用固定坐标）
$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
$TMP = "$env:TEMP\_pg_ui.xml"

function GetXml {
  adb shell uiautomator dump /sdcard/_pg.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_pg.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

function Shot($n) {
  adb shell screencap -p /sdcard/_pp.png 2>$null | Out-Null
  adb pull /sdcard/_pp.png "$OUT\$n.png" 2>$null | Out-Null
  $kb = [math]::Round((Get-Item "$OUT\$n.png").Length / 1KB, 0)
  Write-Host "  SHOT $n (${kb}KB)"
}

function TapDesc($desc, $wait = 2800) {
  $x = GetXml
  $pat = 'content-desc="[^"]*' + [regex]::Escape($desc) + '[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) { Write-Host "  MISS [$desc]"; return $false }
  $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
  $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
  return $true
}

adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
Start-Sleep -Seconds 16

Write-Host '[1] 进家长验证页'
adb shell input tap 900 2248 2>$null | Out-Null
Start-Sleep -Seconds 3
Shot 'S08-parent-gate'

Write-Host '[2] 输入 PIN'
adb shell input text '1234' 2>$null | Out-Null
Start-Sleep -Milliseconds 1200
Shot 'S08b-parent-pin-filled'

Write-Host '[3] 点确认（固定坐标 540,1340）'
adb shell input keyevent 111 2>$null | Out-Null
Start-Sleep -Milliseconds 600
adb shell input tap 540 1340 2>$null | Out-Null
Start-Sleep -Seconds 5
Shot 'S09-parent-engage'

# 打印当前界面文字，确认是否进了家长中心
$c = GetXml
$txt = [regex]::Matches($c, 'content-desc="([^"]{1,20})"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique -First 15
Write-Host '  当前界面：' ($txt -join ' | ')

Write-Host '[4] 家长四 Tab'
TapDesc '拓展' 3500 | Out-Null
Shot 'S10-parent-grow'
TapDesc '攻略' 3000 | Out-Null
Shot 'S11-parent-guide'
TapDesc '我的' 3000 | Out-Null
Shot 'S12-parent-mine'
TapDesc '启蒙' 3000 | Out-Null
Shot 'S13-parent-engage2'
