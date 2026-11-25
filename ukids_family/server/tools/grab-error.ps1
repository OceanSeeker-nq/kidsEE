$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
$TMP = "$env:TEMP\_ge.xml"

function GetXml {
  adb shell uiautomator dump /sdcard/_ge.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_ge.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
Start-Sleep -Seconds 16

adb shell input tap 900 2248 2>$null | Out-Null
Start-Sleep -Seconds 4
adb shell input text '1234' 2>$null | Out-Null
Start-Sleep -Milliseconds 1200
adb shell input keyevent 66 2>$null | Out-Null
Start-Sleep -Seconds 10

adb shell screencap -p /sdcard/_e.png 2>$null | Out-Null
adb pull /sdcard/_e.png "$OUT\ERR.png" 2>$null | Out-Null
$kb = [math]::Round((Get-Item "$OUT\ERR.png").Length / 1KB, 0)
Write-Host "shot ERR.png (${kb}KB)"

$c = GetXml
Write-Host "xml len=$($c.Length)"
$ms = [regex]::Matches($c, '(content-desc|text)="([^"]{1,200})"')
$seen = @{}
foreach ($m in $ms) {
  $v = $m.Groups[2].Value
  if ($v.Trim() -and -not $seen.ContainsKey($v)) { $seen[$v] = 1; Write-Host "  $v" }
}
