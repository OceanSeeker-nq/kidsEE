$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
$TMP = "$env:TEMP\_fs.xml"

function GetXml {
  adb shell uiautomator dump /sdcard/_f.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_f.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

function Shot($n) {
  adb shell screencap -p /sdcard/_f.png 2>$null | Out-Null
  adb pull /sdcard/_f.png "$OUT\$n.png" 2>$null | Out-Null
  $kb = [math]::Round((Get-Item "$OUT\$n.png").Length / 1KB, 0)
  Write-Host "  SHOT $n (${kb}KB)"
}

function TapDesc($desc, $wait = 3200) {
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

function WaitText($needle, $sec = 30) {
  $end = (Get-Date).AddSeconds($sec)
  while ((Get-Date) -lt $end) {
    $c = GetXml
    if ($c -match [regex]::Escape($needle)) { return $true }
    Start-Sleep -Seconds 2
  }
  return $false
}

function Restart {
  adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
  Start-Sleep -Seconds 2
  adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
  Start-Sleep -Seconds 16
}

Restart
Write-Host '[01] home'
Shot 'F01-home'

Write-Host '[02] explore'
TapDesc '探索' 4000 | Out-Null
Shot 'F02-explore'

Write-Host '[03] words'
TapDesc '词句库' 5000 | Out-Null
Shot 'F03-words'

Restart
Write-Host '[04] house from home'
TapDesc '成长小屋' 4500 | Out-Null
Shot 'F04-house'

Restart
Write-Host '[05] learning report from home'
TapDesc '启蒙报告' 4500 | Out-Null
Shot 'F05-learning-report'

Restart
Write-Host '[06] avatar menu -> growth'
adb shell input tap 118 250 2>$null | Out-Null
Start-Sleep -Milliseconds 2000
TapDesc '成长' 4000 | Out-Null
Shot 'F06-growth'

Restart
Write-Host '[07] avatar menu -> me'
adb shell input tap 118 250 2>$null | Out-Null
Start-Sleep -Milliseconds 2000
TapDesc '我的' 4000 | Out-Null
Shot 'F07-me'

Restart
Write-Host '[08] parent gate'
adb shell input tap 900 2248 2>$null | Out-Null
Start-Sleep -Seconds 4
Shot 'F08-parent-gate'
adb shell input text '1234' 2>$null | Out-Null
Start-Sleep -Milliseconds 1200
adb shell input keyevent 66 2>$null | Out-Null
Start-Sleep -Milliseconds 800
adb shell input keyevent 111 2>$null | Out-Null
$ok = WaitText '今天，家里怎么样' 30
Write-Host "  parent entered: $ok"
Start-Sleep -Seconds 3
Shot 'F09-parent-engage'

Write-Host '[09] parent tabs'
TapDesc '拓展' 4500 | Out-Null
Shot 'F10-parent-grow'
TapDesc '攻略' 4000 | Out-Null
Shot 'F11-parent-guide'
TapDesc '我的' 4000 | Out-Null
Shot 'F12-parent-mine'

Write-Host ''
Get-ChildItem $OUT -Filter 'F*.png' | Sort-Object Name | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,0)}} | Format-Table -AutoSize
