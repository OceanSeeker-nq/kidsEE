adb logcat -c 2>$null | Out-Null
adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
Start-Sleep -Seconds 16
adb shell input tap 900 2248 2>$null | Out-Null
Start-Sleep -Seconds 4
adb shell input text '1234' 2>$null | Out-Null
Start-Sleep -Milliseconds 1200
adb shell input keyevent 66 2>$null | Out-Null
Start-Sleep -Seconds 8
Write-Host '--- boundary logs ---'
adb logcat -d 2>$null | Select-String 'TAB_BOUNDARY' | Select-Object -First 30
