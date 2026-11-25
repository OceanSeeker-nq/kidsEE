$TMP = "$env:TEMP\_gate.xml"
adb shell uiautomator dump /sdcard/_g.xml 2>$null | Out-Null
if (Test-Path $TMP) { Remove-Item $TMP -Force }
adb pull /sdcard/_g.xml $TMP 2>$null | Out-Null
$c = [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
Write-Host "len=$($c.Length)"
Write-Host '--- 所有可点击节点 ---'
$ms = [regex]::Matches($c, 'text="([^"]*)"[^>]*clickable="true"[^>]*bounds="([^"]*)"')
foreach ($m in $ms) {
  Write-Host "  TEXT: $($m.Groups[1].Value) @ $($m.Groups[2].Value)"
}
$ms2 = [regex]::Matches($c, 'content-desc="([^"]*)"[^>]*clickable="true"[^>]*bounds="([^"]*)"')
foreach ($m in $ms2) {
  if ($m.Groups[1].Value.Trim()) {
    Write-Host "  DESC: $($m.Groups[1].Value) @ $($m.Groups[2].Value)"
  }
}
Write-Host '--- 所有含义文字 ---'
$ms3 = [regex]::Matches($c, '(content-desc|text)="([^"]{2,40})"')
$seen = @{}
foreach ($m in $ms3) {
  $v = $m.Groups[2].Value
  if (-not $seen.ContainsKey($v)) { $seen[$v] = 1; Write-Host "  $v" }
}
