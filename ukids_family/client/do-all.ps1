Write-Host '=== 1. 生成截图 ==='
flutter test test_shots --update-goldens 2>&1 | Select-String 'All tests|Some tests'

Write-Host '=== 2. 构建 APK ==='
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
flutter build apk --debug --dart-define=API_BASE=http://10.0.2.2:3000 2>&1 | Select-String 'Built|FAILURE'

Write-Host '=== 3. 安装到模拟器 ==='
adb install -r 'build\app\outputs\flutter-apk\app-debug.apk' 2>&1 | Select-Object -Last 1

Write-Host '=== 4. 重启应用 ==='
adb shell am force-stop com.family.sprout_family
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity
Start-Sleep -Seconds 16
Write-Host 'done'
