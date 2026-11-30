# 七牛云上传 - PowerShell 启动脚本
# 用法：右键「使用 PowerShell 运行」，或在终端里 .\启动上传.ps1

$ErrorActionPreference = 'Stop'
$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Set-Location $PSScriptRoot

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  七牛云上传 - P1.kidsee + 解压目录" -ForegroundColor Cyan
Write-Host "  桶: kidee    区域: 华东" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

# 检查 python
$py = Get-Command python -ErrorAction SilentlyContinue
if (-not $py) {
    Write-Host "[错误] 找不到 python，请先安装 Python 3 并加入 PATH" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}

# 检查依赖
$hasQiniu = $true
try {
    python -c "import qiniu" 2>$null | Out-Null
} catch {
    $hasQiniu = $false
}

if (-not $hasQiniu) {
    Write-Host "[准备] 首次运行，正在安装依赖 qiniu ..." -ForegroundColor Yellow
    python -m pip install qiniu
    if ($LASTEXITCODE -ne 0) {
        Write-Host ""
        Write-Host "[错误] 依赖安装失败，请手动执行：" -ForegroundColor Red
        Write-Host "       python -m pip install qiniu" -ForegroundColor Yellow
        Read-Host "按回车退出"
        exit 1
    }
    Write-Host ""
}

# 跑上传
python upload_qiniu.py $args

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  结束" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Read-Host "按回车关闭"
