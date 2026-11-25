$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
$TMP = "$env:TEMP\_p2_ui.xml"

function GetXml {
  adb shell uiautomator dump /sdcard/_p2.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_p2.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

function Shot($n) {
  adb shell screencap -p /sdcard/_p2.png 2>$null | Out-Null
  adb pull /sdcard/_p2.png "$OUT\$n.png" 2>$null | Out-Null
  $kb = [math]::Round((Get-Item "$OUT\$n.png").Length / 1KB, 0)
  Write-Host "  SHOT $n (${kb}KB)"
  return $kb
}

# 等界面出现指定关键字（最多 N 秒）
function WaitText($needle, $sec = 30) {
  $end = (Get-Date).AddSeconds($sec)
  while ((Get-Date) -lt $end) {
    $c = GetXml
    if ($c -match [regex]::Escape($needle)) { return $true }
    Start-Sleep -Seconds 2
  }
  return $false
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
  return $true
}

adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
Start-Sleep -Seconds 16

Write-Host '[1] 家长验证页'
adb shell input tap 900 2248 2>$null | Out-Null
$ok = WaitText '家长密码' 20
Write-Host "  页面出现家长密码输入: $ok"
Start-Sleep -Seconds 2
Shot 'S08-parent-gate'

Write-Host '[2] 输入 PIN'
adb shell input text '1234' 2>$null | Out-Null
Start-Sleep -Milliseconds 1500
adb shell input keyevent 111 2>$null | Out-Null
Start-Sleep -Milliseconds 800
Shot 'S08b-parent-pin'

Write-Host '[3] 提交（扫描'确认'按钮）'
$submitted = $false
$x = GetXml
$m = [regex]::Match($x, 'content-desc="[^"]*(确认|进入|验证|解锁)[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
if ($m.Success) {
  $cx = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  $cy = [int](([int]$m.Groups[3].Value + [int]$m.Groups[5].Value) / 2)
  Write-Host "  找到提交按钮: $($m.Groups[1].Value) @ $cx,$cy"
  adb shell input tap $cx $cy 2>$null | Out-Null
  $submitted = $true
} else {
  Write-Host '  未找到提交按钮，用固定坐标 540,1340'
  adb shell input tap 540 1340 2>$null | Out-Null
  $submitted = $true
}

Write-Host '[4] 等家长中心加载（最多 40 秒）'
$loaded = WaitText '总览' 40
if (-not $loaded) { $loaded = WaitText '启蒙' 15 }
if (-not $loaded) { $loaded = WaitText '今天，家里怎么样' 15 }
Write-Host "  家长中心已加载: $loaded"
Start-Sleep -Seconds 3
$kb = Shot 'S09-parent-engage'
Write-Host "  截图大小 ${kb}KB"

Write-Host '[5] 家长四 Tab'
Start-Sleep -Seconds 2
TapDesc '拓展' 4500 | Out-Null
Start-Sleep -Seconds 3
Shot 'S10-parent-grow'
TapDesc '攻略' 4000 | Out-Null
Start-Sleep -Seconds 2
Shot 'S11-parent-guide'
TapDesc '我的' 4000 | Out-Null
Start-Sleep -Seconds 2
Shot 'S12-parent-mine'
