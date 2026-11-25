# 全页面截图：纯坐标点击，不依赖 uiautomator 文字匹配
# 屏幕 1080x2400
$ErrorActionPreference = 'Continue'
$PKG = 'com.family.sprout_family'
$ACT = 'com.family.sprout_family/.MainActivity'
$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
New-Item -ItemType Directory -Path $OUT -Force | Out-Null

function Shot($n) {
  adb shell screencap -p /sdcard/_s.png 2>$null | Out-Null
  adb pull /sdcard/_s.png "$OUT\$n.png" 2>$null | Out-Null
  Write-Host "  -> $n.png"
}
function Tap($x, $y, $ms = 1500) {
  adb shell input tap $x $y 2>$null | Out-Null
  Start-Sleep -Milliseconds $ms
}

Write-Host '[1] 启动'
adb shell am force-stop $PKG 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n $ACT 2>$null | Out-Null
Start-Sleep -Seconds 14
Shot '01-login'

Write-Host '[2] 登录'
Tap 540 905 600
adb shell input text 'parent' 2>$null | Out-Null
Start-Sleep -Milliseconds 500
Tap 540 1089 600
adb shell input text 'family123' 2>$null | Out-Null
Start-Sleep -Milliseconds 500
adb shell input keyevent 111 2>$null | Out-Null
Start-Sleep -Milliseconds 800
Tap 540 1275 5000
Shot '02-select-child'

Write-Host '[3] 选孩子'
Tap 540 1145 8000
Shot '03-home-today'

Write-Host '[4] 探索 Tab'
Tap 540 2248 3500
Shot '04-explore'

Write-Host '[5] 词句库卡片'
Tap 540 510 3500
Shot '05-words'

Write-Host '[6] 返回今日'
Tap 180 2248 2500

Write-Host '[7] 头像菜单'
Tap 118 250 2000
Shot '06-profile-menu'

Write-Host '[8] 成长'
Tap 540 560 3500
Shot '07-growth'
Tap 180 2248 2500

Write-Host '[9] 我的'
Tap 118 250 1500
Tap 540 700 3500
Shot '08-me'
Tap 180 2248 2000

Write-Host '[10] 家长中心'
Tap 900 2248 3500
Shot '09-parent-gate'
adb shell input text '1234' 2>$null | Out-Null
Start-Sleep -Milliseconds 800
adb shell input keyevent 111 2>$null | Out-Null
Start-Sleep -Milliseconds 500
Shot '10-parent-gate-filled'
Tap 540 1340 5000
Shot '11-parent-overview'

Write-Host '[11] 家长四 Tab'
Tap 300 2248 3000
Shot '12-parent-grow'
Tap 250 2248 3000
Shot '13-parent-guide'
Tap 950 2248 3000
Shot '14-parent-mine'

Write-Host ''
Get-ChildItem $OUT -Filter *.png | Sort-Object Name | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,0)}} | Format-Table -AutoSize
