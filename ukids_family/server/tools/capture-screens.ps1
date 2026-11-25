# 真机（模拟器）全页面截图
# 关键：不用 keyevent 4（返回键会退出 Flutter 应用），只用 Tab / 点击导航。

$ErrorActionPreference = 'Continue'
$PKG = 'com.family.sprout_family'
$ACT = 'com.family.sprout_family/.MainActivity'
$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
if (-not (Test-Path $OUT)) { New-Item -ItemType Directory -Path $OUT -Force | Out-Null }

function Shot($name) {
  adb shell screencap -p /sdcard/_s.png 2>$null | Out-Null
  adb pull /sdcard/_s.png "$OUT\$name.png" 2>$null | Out-Null
  Write-Host "  shot -> $name.png"
}

function UiXml {
  adb shell uiautomator dump /sdcard/_ui.xml 2>$null | Out-Null
  return ((adb shell cat /sdcard/_ui.xml 2>$null) -join '')
}

function TapDesc($desc) {
  $x = UiXml
  $m = [regex]::Match($x, 'content-desc="' + [regex]::Escape($desc) + '"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  if (-not $m.Success) {
    $m = [regex]::Match($x, 'text="' + [regex]::Escape($desc) + '"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  }
  if ($m.Success) {
    $cx = ([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2
    $cy = ([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2
    adb shell input tap $cx $cy 2>$null | Out-Null
    Start-Sleep -Milliseconds 1800
    return $true
  }
  Write-Host "  (not found: $desc)"
  return $false
}

function WaitHome($sec = 40) {
  $end = (Get-Date).AddSeconds($sec)
  while ((Get-Date) -lt $end) {
    $x = UiXml
    if ($x -like '*今日*' -and $x -like '*探索*') { return $x }
    Start-Sleep -Seconds 2
  }
  return (UiXml)
}

Write-Host '== 启动 =='
adb shell am force-stop $PKG 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n $ACT 2>$null | Out-Null
Start-Sleep -Seconds 12

Write-Host '== 1. 登录页 =='
Shot '01-login'

Write-Host '== 2. 登录 =='
adb shell input tap 540 905 2>$null | Out-Null
Start-Sleep -Milliseconds 600
adb shell input text 'parent' 2>$null | Out-Null
Start-Sleep -Milliseconds 400
adb shell input tap 540 1089 2>$null | Out-Null
Start-Sleep -Milliseconds 600
adb shell input text 'family123' 2>$null | Out-Null
Start-Sleep -Milliseconds 400
adb shell input keyevent 111 2>$null | Out-Null
Start-Sleep -Milliseconds 800
adb shell input tap 540 1275 2>$null | Out-Null
Start-Sleep -Seconds 5
Shot '02-select-child'

Write-Host '== 3. 进入孩子首页 =='
adb shell input tap 540 1145 2>$null | Out-Null
$x = WaitHome 40
Start-Sleep -Seconds 2
Shot '03-home-today'

Write-Host '== 4. 探索 =='
if (TapDesc '探索') { Start-Sleep -Seconds 3; Shot '04-explore' }

Write-Host '== 5. 词句库 =='
if (TapDesc '词句库') { Start-Sleep -Seconds 3; Shot '05-words' }

Write-Host '== 6. 回到今日 =='
TapDesc '今日' | Out-Null
Start-Sleep -Seconds 2

Write-Host '== 7. 头像菜单 =='
TapDesc '更多' | Out-Null
Start-Sleep -Seconds 2
Shot '06-profile-menu'

Write-Host '== 8. 成长页 =='
if (TapDesc '成长') { Start-Sleep -Seconds 3; Shot '07-growth' }

Write-Host '== 9. 回今日再进我的 =='
TapDesc '今日' | Out-Null
Start-Sleep -Seconds 2
TapDesc '更多' | Out-Null
Start-Sleep -Seconds 1
if (TapDesc '我的') { Start-Sleep -Seconds 3; Shot '08-me' }
TapDesc '今日' | Out-Null
Start-Sleep -Seconds 1

Write-Host '== 10. 家长中心 =='
if (TapDesc '家长') {
  Start-Sleep -Seconds 3
  Shot '09-parent-gate'
  # 输入 PIN
  adb shell input tap 540 1200 2>$null | Out-Null
  Start-Sleep -Milliseconds 600
  adb shell input text '1234' 2>$null | Out-Null
  Start-Sleep -Milliseconds 600
  adb shell input keyevent 111 2>$null | Out-Null
  Start-Sleep -Milliseconds 500
  $x = UiXml
  if ($x -like '*确认*') {
    $m = [regex]::Match($x, 'content-desc="确认"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
    if ($m.Success) {
      $cx = ([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2
      $cy = ([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2
      adb shell input tap $cx $cy 2>$null | Out-Null
    }
  }
  Start-Sleep -Seconds 4
  Shot '10-parent-overview'
  if (TapDesc '报告') { Start-Sleep -Seconds 3; Shot '11-parent-reports' }
  if (TapDesc '拓展') { Start-Sleep -Seconds 3; Shot '12-parent-grow' }
  if (TapDesc '攻略') { Start-Sleep -Seconds 2; Shot '13-parent-guide' }
  if (TapDesc '我的') { Start-Sleep -Seconds 2; Shot '14-parent-mine' }
}

Write-Host ''
Get-ChildItem $OUT -Filter *.png | Sort-Object Name | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,0)}} | Format-Table -AutoSize
