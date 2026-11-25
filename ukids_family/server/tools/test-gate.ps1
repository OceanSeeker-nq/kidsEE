$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
$TMP = "$env:TEMP\_gte.xml"

function GetXml {
  adb shell uiautomator dump /sdcard/_gt.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_gt.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

function Shot($n) {
  adb shell screencap -p /sdcard/_gt.png 2>$null | Out-Null
  adb pull /sdcard/_gt.png "$OUT\$n.png" 2>$null | Out-Null
  $kb = [math]::Round((Get-Item "$OUT\$n.png").Length / 1KB, 0)
  Write-Host "  SHOT $n (${kb}KB)"
}

Write-Host '[1] open parent gate'
adb shell input tap 900 2248 2>$null | Out-Null
Start-Sleep -Seconds 4
Shot 'T01-gate'

Write-Host '[2] type pin'
adb shell input text '1234' 2>$null | Out-Null
Start-Sleep -Milliseconds 1500
adb shell input keyevent 111 2>$null | Out-Null
Start-Sleep -Milliseconds 800

Write-Host '[3] find submit button in xml'
$x = GetXml
Write-Host "  xml len=$($x.Length)"
$all = [regex]::Matches($x, '(text|content-desc)="([^"]{1,30})"')
$uniq = @{}
foreach ($m in $all) {
  $v = $m.Groups[2].Value
  if ($v.Trim() -and -not $uniq.ContainsKey($v)) { $uniq[$v] = 1 }
}
Write-Host '  texts:' (($uniq.Keys | Select-Object -First 20) -join ' | ')

Write-Host '[4] tap confirm (fixed 540,1340)'
adb shell input tap 540 1340 2>$null | Out-Null
Start-Sleep -Seconds 8
Shot 'T02-after-submit'

Write-Host '[5] dump after'
$x2 = GetXml
Write-Host "  xml len=$($x2.Length)"
$all2 = [regex]::Matches($x2, '(text|content-desc)="([^"]{1,60})"')
$uniq2 = @{}
foreach ($m in $all2) {
  $v = $m.Groups[2].Value
  if ($v.Trim() -and -not $uniq2.ContainsKey($v)) { $uniq2[$v] = 1 }
}
Write-Host '  texts:' (($uniq2.Keys | Select-Object -First 25) -join ' | ')
