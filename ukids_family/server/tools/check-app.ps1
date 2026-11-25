Write-Host '--- focus ---'
adb shell dumpsys window 2>$null | Select-String 'mCurrentFocus' | Select-Object -First 1

Write-Host '--- crash ---'
adb logcat -d -t 300 2>$null | Select-String 'FATAL|AndroidRuntime|sprout_family' | Select-Object -Last 12

Write-Host '--- screen ---'
adb shell screencap -p /sdcard/_c.png 2>$null | Out-Null
adb pull /sdcard/_c.png "$env:TEMP\_c.png" 2>$null | Out-Null
$kb = [math]::Round((Get-Item "$env:TEMP\_c.png").Length / 1KB, 0)
Write-Host "screenshot size: ${kb}KB"
