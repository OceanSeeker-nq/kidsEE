adb logcat -d -t 800 2>$null | Select-String 'flutter|Exception|Error' | Select-Object -Last 40
