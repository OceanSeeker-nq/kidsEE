$TMP = "$env:TEMP\_ph.xml"
adb shell uiautomator dump /sdcard/_ph.xml 2>$null | Out-Null
if (Test-Path $TMP) { Remove-Item $TMP -Force }
adb pull /sdcard/_ph.xml $TMP 2>$null | Out-Null
$c = [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
Write-Host "len=$($c.Length)"
$ms = [regex]::Matches($c, 'content-desc="([^"]{1,40})"')
$seen = @{}
foreach ($m in $ms) {
  $v = $m.Groups[1].Value
  if ($v.Trim() -and -not $seen.ContainsKey($v)) { $seen[$v] = 1; Write-Host "  $v" }
}
