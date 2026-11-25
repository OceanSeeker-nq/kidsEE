$TMP = "$env:TEMP\_fe.xml"
adb shell uiautomator dump /sdcard/_fe.xml 2>$null | Out-Null
if (Test-Path $TMP) { Remove-Item $TMP -Force }
adb pull /sdcard/_fe.xml $TMP 2>$null | Out-Null
$c = [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
$ms = [regex]::Matches($c, '(content-desc|text)="([^"]{1,400})"')
$seen = @{}
foreach ($m in $ms) {
  $v = $m.Groups[2].Value
  if ($v.Trim() -and -not $seen.ContainsKey($v)) {
    $seen[$v] = 1
    Write-Host '====='
    Write-Host $v
  }
}
