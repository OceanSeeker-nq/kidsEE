# 单页截图：启动 → 点一次 → 截图 → 退出
# 参数：-Name 输出名 -Path 点击路径（用 | 分隔的 desc）
param(
  [string]$Name = 'page',
  [string]$Path = 'NONE',
  [string]$Pin = 'NONE'
)

$OUT = 'C:\Users\whyli\Desktop\ukids\ukids_family\docs\screenshots\device'
New-Item -ItemType Directory -Path $OUT -Force | Out-Null
$TMP = "$env:TEMP\_one_ui.xml"

function GetXml {
  adb shell uiautomator dump /sdcard/_o.xml 2>$null | Out-Null
  if (Test-Path $TMP) { Remove-Item $TMP -Force -ErrorAction SilentlyContinue }
  adb pull /sdcard/_o.xml $TMP 2>$null | Out-Null
  if (-not (Test-Path $TMP)) { return '' }
  return [System.IO.File]::ReadAllText($TMP, [System.Text.Encoding]::UTF8)
}

function TapDesc($desc, $wait = 3000) {
  $x = GetXml
  $pat = 'content-desc="' + [regex]::Escape($desc) + '"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
  $m = [regex]::Match($x, $pat)
  if (-not $m.Success) {
    $pat2 = 'content-desc="[^"]*' + [regex]::Escape($desc) + '[^"]*"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
    $m = [regex]::Match($x, $pat2)
  }
  if (-not $m.Success) { Write-Host "  MISS [$desc]"; return $false }
  $cx = [int](([int]$m.Groups[1].Value + [int]$m.Groups[3].Value) / 2)
  $cy = [int](([int]$m.Groups[2].Value + [int]$m.Groups[4].Value) / 2)
  adb shell input tap $cx $cy 2>$null | Out-Null
  Start-Sleep -Milliseconds $wait
  Write-Host "  TAP [$desc]"
  return $true
}

# 重启到今日页
adb shell am force-stop com.family.sprout_family 2>$null | Out-Null
Start-Sleep -Seconds 2
adb shell am start -n com.family.sprout_family/.MainActivity 2>$null | Out-Null
Start-Sleep -Seconds 16

# 按路径点击
if ($Path -ne 'NONE' -and $Path -ne '') {
  foreach ($seg in $Path.Split('|')) {
    $s = $seg.Trim()
    if ($s -eq '') { continue }
    if ($s -eq 'AVATAR') {
      # 头像：uiautomator 把 🌼 输出为 HTML 实体，匹配 clickable 节点
      $x = GetXml
      $am = [regex]::Match($x, 'clickable="true"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"[^>]*?content-desc="[^"]{0,20}"')
      if (-not $am.Success) {
        # 退化：头像在标题左侧，固定坐标
        adb shell input tap 118 250 2>$null | Out-Null
        Start-Sleep -Milliseconds 2200
        Write-Host '  TAP avatar (fixed)'
      } else {
        $cx = [int](([int]$am.Groups[1].Value + [int]$am.Groups[3].Value) / 2)
        $cy = [int](([int]$am.Groups[2].Value + [int]$am.Groups[4].Value) / 2)
        adb shell input tap $cx $cy 2>$null | Out-Null
        Start-Sleep -Milliseconds 2200
        Write-Host "  TAP avatar @ $cx,$cy"
      }
      continue
    }
    TapDesc $s | Out-Null
  }
  Start-Sleep -Seconds 2
}

# 可选：输入 PIN 并确认
if ($Pin -ne 'NONE' -and $Pin -ne '') {
  adb shell input text $Pin 2>$null | Out-Null
  Start-Sleep -Milliseconds 1200
  adb shell input keyevent 111 2>$null | Out-Null
  Start-Sleep -Milliseconds 800
  TapDesc '确认' 6000 | Out-Null
  Start-Sleep -Seconds 3
}

# 截图
adb shell screencap -p /sdcard/_one.png 2>$null | Out-Null
adb pull /sdcard/_one.png "$OUT\$Name.png" 2>$null | Out-Null
$sz = [math]::Round((Get-Item "$OUT\$Name.png").Length / 1KB, 0)
Write-Host "  SAVED $Name.png (${sz}KB)"
