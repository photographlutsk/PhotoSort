@echo off
chcp 65001 >nul
setlocal

set "SILENT=0"
if /I "%~1"=="/silent" set "SILENT=1"

net session >nul 2>&1
if errorlevel 1 (
    echo Потрібні права адміністратора для встановлення сертифіката...
    if "%SILENT%"=="1" (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '/silent' -Verb RunAs -Wait"
    ) else (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    )
    exit /b %errorlevel%
)

set "CER=%~dp0PhotoSort-LocalCert.cer"
if not exist "%CER%" (
    echo [Помилка] Не знайдено файл сертифіката: "%CER%"
    if "%SILENT%"=="0" pause
    exit /b 1
)

echo Встановлення локального сертифіката PhotoSort у довірені сховища Windows...
certutil -addstore -f Root "%CER%"
if errorlevel 1 (
    echo [Помилка] Не вдалося додати сертифікат до Root.
    if "%SILENT%"=="0" pause
    exit /b 1
)

certutil -addstore -f TrustedPublisher "%CER%"
if errorlevel 1 (
    echo [Помилка] Не вдалося додати сертифікат до TrustedPublisher.
    if "%SILENT%"=="0" pause
    exit /b 1
)

echo.
echo [Готово] Локальний сертифікат PhotoSort успішно додано до:
echo   - Довірені кореневі центри сертифікації (Root)
echo   - Довірені видавці (TrustedPublisher)
echo.
if "%SILENT%"=="0" pause
exit /b 0
