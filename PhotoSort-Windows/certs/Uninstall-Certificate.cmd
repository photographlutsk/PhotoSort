@echo off
chcp 65001 >nul
setlocal

set "SILENT=0"
if /I "%~1"=="/silent" set "SILENT=1"

net session >nul 2>&1
if errorlevel 1 (
    echo Потрібні права адміністратора для видалення сертифіката...
    if "%SILENT%"=="1" (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '/silent' -Verb RunAs -Wait"
    ) else (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    )
    exit /b %errorlevel%
)

echo Видалення локального сертифіката PhotoSort із довірених сховищ Windows...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem Cert:\LocalMachine\Root, Cert:\LocalMachine\TrustedPublisher, Cert:\CurrentUser\Root, Cert:\CurrentUser\TrustedPublisher -ErrorAction SilentlyContinue | Where-Object { $_.Subject -like '*PhotoSort Local Code Signing*' } | ForEach-Object { Write-Host ('Видалено: ' + $_.PSPath + ' [' + $_.Thumbprint + ']'); Remove-Item -Path $_.PSPath -Force -ErrorAction SilentlyContinue }"

echo.
echo [Готово] Локальний сертифікат PhotoSort видалено (якщо він був встановлений).
echo.
if "%SILENT%"=="0" pause
exit /b 0
