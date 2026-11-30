@echo off
chcp 65001 >nul
setlocal

cd /d "%~dp0"

echo ============================================================
echo   七牛云上传 - P1.kidsee + 解压目录
echo   桶: kidee    区域: 华东
echo ============================================================
echo.

where python >nul 2>nul
if errorlevel 1 (
    echo [错误] 找不到 python，请先安装 Python 3 并加入 PATH
    echo.
    pause
    exit /b 1
)

python -c "import qiniu" >nul 2>nul
if errorlevel 1 (
    echo [准备] 首次运行，正在安装依赖 qiniu ...
    python -m pip install qiniu
    if errorlevel 1 (
        echo.
        echo [错误] 依赖安装失败，请检查网络或手动执行:
        echo        python -m pip install qiniu
        pause
        exit /b 1
    )
    echo.
)

python upload_qiniu.py %*

echo.
echo ============================================================
echo   结束
echo ============================================================
pause
