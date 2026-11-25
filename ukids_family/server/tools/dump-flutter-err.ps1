Write-Host '--- 最近的 flutter 异常 ---'
adb logcat -d -t 600 2>$null | Select-String 'flutter|Exception|Error|═══' | Select-Object -Last 40
