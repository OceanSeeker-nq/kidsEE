# 启用 Flutter 语义树后 dump 界面文字
# Flutter 需要先点击语义占位或调用 accessibility，uiautomator 才有输出
adb shell settings put secure enabled_accessibility_services com.android.talkback/com.android.talkback.TalkBackService 2>$null | Out-Null
Start-Sleep -Milliseconds 800
adb shell uiautomator dump /sdcard/_p2.xml 2>$null | Out-Null
$raw = (adb shell cat /sdcard/_p2.xml 2>$null) -join ''
Write-Host "len=$($raw.Length)"

# 提取所有 content-desc 与 text
$matches = [regex]::Matches($raw, '(content-desc|text)="([^"]+)"')
$seen = @{}
foreach ($m in $matches) {
  $v = $m.Groups[2].Value
  if ($v.Trim().Length -gt 0 -and $v -ne 'null' -and -not $seen.ContainsKey($v)) {
    $seen[$v] = $true
    Write-Host "TXT: $v"
  }
}
