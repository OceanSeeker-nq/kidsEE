# 探测当前界面包含哪些关键词
$keys = @('今日','探索','家长','小芽成长','朵朵','登录','词句库','更多','成长','我的','总览','报告','拓展','攻略','设置','PIN','家长密码')
adb shell uiautomator dump /sdcard/_p.xml 2>$null | Out-Null
$x = (adb shell cat /sdcard/_p.xml 2>$null) -join ''
foreach ($k in $keys) {
  if ($x -match [regex]::Escape($k)) { Write-Host "FOUND: $k" }
}
Write-Host "--- length: $($x.Length) ---"
