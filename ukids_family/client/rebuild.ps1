$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
Write-Host '=== build ==='
flutter build apk --debug --dart-define=API_BASE=http://10.0.2.2:3000 2>&1 | Select-String 'Built|FAILURE'
Write-Host '=== install ==='
adb install -r 'build\app\outputs\flutter-apk\app-debug.apk' 2>&1 | Select-Object -Last 1
Write-Host '=== restart ==='
adb shell am force-stop com.family.sprout_family
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity
Start-Sleep -Seconds 16
Write-Host 'ok'
