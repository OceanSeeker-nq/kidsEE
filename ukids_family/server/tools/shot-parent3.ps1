$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
$TMP = "$env:TEMP\_p3.xml"

function GetXml {
  adb shell uiautomator dump /sdcard/_p3.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_p3.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

function Shot($n) {
  adb shell screencap -p /sdcard/_p3.png 2>$null | Out-Null
  adb pull /sdcard/_p3.png "$OUT\$n.png" 2>$null | Out-Null
  $kb = [math]::Round((Get-Item "$OUT\$n.png").Length / 1KB, 0)
  Write-Host "  SHOT $n (${kb}KB)"
}

function TapDesc($desc, $wait = 3500) {
  $x = GetXml
  $pat = 'content-desc="[^"]*' + [regex]::Escape($desc) + '[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) { Write-Host "  MISS [$desc]"; return $false }
  $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
  $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
  Write-Host "  TAP [$desc] @ $cx,$cy"
  return $true
}

function WaitText($needle, $sec = 40) {
  $end = (Get-Date).AddSeconds($sec)
  while ((Get-Date) -lt $end) {
    $c = GetXml
    if ($c -match [regex]::Escape($needle)) { return $true }
    Start-Sleep -Seconds 2
  }
  return $false
}

adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
Start-Sleep -Seconds 16

Write-Host '[1] 家长验证页'
adb shell input tap 900 2248 2>$null | Out-Null
Start-Sleep -Seconds 4
Shot 'P01-gate'

Write-Host '[2] 输入 PIN 并按回车提交'
adb shell input text '1234' 2>$null | Out-Null
Start-Sleep -Milliseconds 1200
adb shell input keyevent 66 2>$null | Out-Null
Start-Sleep -Milliseconds 800
adb shell input keyevent 111 2>$null | Out-Null

Write-Host '[3] 等家长中心'
$ok = WaitText '今天，家里怎么样' 30
if (-not $ok) { $ok = WaitText '总览' 10 }
if (-not $ok) { $ok = WaitText '启蒙' 10 }
Write-Host "  家长中心已进入: $ok"
Start-Sleep -Seconds 3
Shot 'P02-parent-overview'

Write-Host '[4] 家长四 Tab'
TapDesc '拓展' 4500 | Out-Null
Shot 'P03-parent-grow'
TapDesc '攻略' 4000 | Out-Null
Shot 'P04-parent-guide'
TapDesc '我的' 4000 | Out-Null
Shot 'P05-parent-mine'
