# 截图辅助脚本：adb 截屏并拉回本地。
#
# 用法：
#   .\shot.ps1 -Dir "01-空白-手机" -Name "01-启动页"
#
# 踩坑记录：
#   1. 不能用 `adb shell screencap -p` 直接重定向到文件 —— Windows 下
#      PowerShell 会把字节流当文本、顺手把 LF 换成 CRLF，PNG 就坏了。
#      正确做法是设备侧落盘 + adb pull 拉二进制。
#   2. 原生 exe 往 stderr 写进度时，PowerShell 会按行包成 ErrorRecord，
#      在 $ErrorActionPreference='Stop' 下会把整个脚本打断。
#      这里统一用 cmd /c 跑，只取退出码，不碰 PowerShell 的错误流。
param(
    [Parameter(Mandatory = $true)][string]$Dir,
    [Parameter(Mandatory = $true)][string]$Name
)

$adb = 'D:\Android\Sdk\platform-tools\adb.exe'
$base = Split-Path -Parent $MyInvocation.MyCommand.Path
$target = Join-Path $base $Dir
if (-not (Test-Path $target)) { New-Item -ItemType Directory -Force -Path $target | Out-Null }

$file = Join-Path $target "$Name.png"
if (Test-Path $file) { Remove-Item $file -Force }

$remote = '/sdcard/_shot.png'
cmd /c "`"$adb`" shell screencap -p $remote >nul 2>nul"
cmd /c "`"$adb`" pull $remote `"$file`" >nul 2>nul"
cmd /c "`"$adb`" shell rm -f $remote >nul 2>nul"

if ((Test-Path $file) -and (Get-Item $file).Length -gt 1000) {
    $size = (Get-Item $file).Length
    Write-Output "OK  $Dir/$Name.png  ($([math]::Round($size/1024,1)) KB)"
} else {
    Write-Output "FAILED $Dir/$Name"
    exit 1
}
