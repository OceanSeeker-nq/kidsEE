# 强制回到今日页：重启应用
adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
Start-Sleep -Seconds 16

# 检查是否在今日页
$TMP = "$env:TEMP\_reset_ui.xml"
adb shell uiautomator dump /sdcard/_r.xml 2>$null | Out-Null
adb pull /sdcard/_r.xml $TMP 2>$null | Out-Null
$x = [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
Write-Host "len=$($x.Length)"
if ($x.Contains('今日')) { Write-Host 'AT_HOME' }
elseif ($x.Contains('朵朵')) { Write-Host 'AT_PICKER' }
elseif ($x.Contains('小芽成长')) { Write-Host 'AT_LOGIN' }
else { Write-Host 'UNKNOWN' }
