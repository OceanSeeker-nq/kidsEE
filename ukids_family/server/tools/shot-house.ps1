$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
$TMP = "$env:TEMP\_sh.xml"

function GetXml {
  adb shell uiautomator dump /sdcard/_sh.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_sh.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

function Shot($n) {
  adb shell screencap -p /sdcard/_sh.png 2>$null | Out-Null
  adb pull /sdcard/_sh.png "$OUT\$n.png" 2>$null | Out-Null
  $kb = [math]::Round((Get-Item "$OUT\$n.png").Length / 1KB, 0)
  Write-Host "  SHOT $n (${kb}KB)"
}

# 向上滚动直到找到目标文案，找到则点击
function ScrollAndTap($needle, $maxScroll = 6) {
  for ($i = 0; $i -lt $maxScroll; $i++) {
    $x = GetXml
    $pat = 'content-desc="[^"]*' + [regex]::Escape($needle) + '[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
    $m = [regex]::Match($x, $pat)
    if ($m.Success) {
      $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
      $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
      adb shell input tap $cx $cy 2>$null | Out-Null
      Start-Sleep -Milliseconds 4000
      Write-Host "  TAP [$needle] @ $cx,$cy"
      return $true
    }
    # 向上滑一屏（内容向上走）
    adb shell input swipe 540 1600 540 900 300 2>$null | Out-Null
    Start-Sleep -Milliseconds 1200
  }
  Write-Host "  MISS [$needle]"
  return $false
}

function Restart {
  adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
  Start-Sleep -Seconds 2
  adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
  Start-Sleep -Seconds 16
}

Restart
Write-Host '[1] house'
ScrollAndTap '成长小屋' | Out-Null
Shot 'H01-house'

Restart
Write-Host '[2] learning report'
ScrollAndTap '启蒙报告' | Out-Null
Shot 'H02-learning-report'
