@echo off
chcp 65001 >nul
setlocal EnableExtensions

set "SILENT=0"
set "RELOCATED=0"
for %%A in (%*) do (
    if /I "%%~A"=="/silent" set "SILENT=1"
    if /I "%%~A"=="/relocated" set "RELOCATED=1"
)

:: Самокопіювання у %TEMP%, якщо скрипт запущено з папки PhotoSort (щоб розблокувати її видалення)
set "SELF_DIR=%~dp0"
set "TEMP_DIR=%TEMP%\"
if "%RELOCATED%"=="0" (
    if /I not "%SELF_DIR%"=="%TEMP_DIR%" (
        echo "%SELF_DIR%" | findstr /I /C:"\PhotoSort" >nul
        if not errorlevel 1 (
            set "RUNNER=%TEMP%\PhotoSort-ForceUninstall-Runner.bat"
            copy /Y "%~f0" "%RUNNER%" >nul 2>&1
            if exist "%RUNNER%" (
                if "%SILENT%"=="1" (
                    start "" /D "%TEMP%" "%RUNNER%" /relocated /silent
                ) else (
                    start "" /D "%TEMP%" "%RUNNER%" /relocated
                )
                exit /b 0
            )
        )
    )
)

:: Автопідвищення прав адміністратора (UAC)
net session >nul 2>&1
if errorlevel 1 (
    echo Потрібні права адміністратора для примусового видалення PhotoSort...
    if "%SILENT%"=="1" (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '/relocated','/silent' -Verb RunAs -Wait"
    ) else (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '/relocated' -Verb RunAs"
    )
    exit /b %errorlevel%
)

if "%SILENT%"=="0" (
    echo.
    echo ================================================================
    echo   PhotoSort — Примусове повне видалення
    echo ================================================================
    echo.
    echo Буде примусово завершено процеси PhotoSort, видалено файли
    echo програми, ярлики, записи реєстру та локальний сертифікат.
    echo.
    set /p "CONFIRM=Продовжити? (Y/N): "
    if /I not "%CONFIRM%"=="Y" if /I not "%CONFIRM%"=="YES" if /I not "%CONFIRM%"=="Т" (
        echo Скасовано.
        pause
        exit /b 0
    )
)

echo [1/5] Завершення процесів PhotoSort...
taskkill /F /IM "PhotoSort.exe" >nul 2>&1
taskkill /F /IM "unins000.exe" >nul 2>&1
taskkill /F /IM "unins001.exe" >nul 2>&1
timeout /t 1 /nobreak >nul

echo [2/5] Видалення папок програми та налаштувань...
call :RemoveRegisteredDir "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1"
call :RemoveRegisteredDir "HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1"
call :RemoveRegisteredDir "HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1"
call :SafeRmdir "%ProgramFiles%\PhotoSort"
call :SafeRmdir "%ProgramFiles(x86)%\PhotoSort"
call :SafeRmdir "%LOCALAPPDATA%\Programs\PhotoSort"
call :SafeRmdir "%LOCALAPPDATA%\PhotoSort"
call :SafeRmdir "%APPDATA%\PhotoSort"

echo [3/5] Видалення ярликів...
del /F /Q "%USERPROFILE%\Desktop\PhotoSort.lnk" >nul 2>&1
del /F /Q "%PUBLIC%\Desktop\PhotoSort.lnk" >nul 2>&1
if defined OneDrive del /F /Q "%OneDrive%\Desktop\PhotoSort.lnk" >nul 2>&1
if defined OneDriveConsumer del /F /Q "%OneDriveConsumer%\Desktop\PhotoSort.lnk" >nul 2>&1
if defined OneDriveCommercial del /F /Q "%OneDriveCommercial%\Desktop\PhotoSort.lnk" >nul 2>&1
del /F /Q "%ProgramData%\Microsoft\Windows\Start Menu\Programs\PhotoSort.lnk" >nul 2>&1
del /F /Q "%APPDATA%\Microsoft\Windows\Start Menu\Programs\PhotoSort.lnk" >nul 2>&1
rmdir /S /Q "%ProgramData%\Microsoft\Windows\Start Menu\Programs\PhotoSort" >nul 2>&1
rmdir /S /Q "%APPDATA%\Microsoft\Windows\Start Menu\Programs\PhotoSort" >nul 2>&1

echo [4/5] Очищення записів реєстру...
reg delete "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1" /f >nul 2>&1
reg delete "HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1" /f >nul 2>&1
reg delete "HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1" /f >nul 2>&1
reg delete "HKCR\Directory\shell\PhotoSort" /f >nul 2>&1
reg delete "HKCR\Directory\Background\shell\PhotoSort" /f >nul 2>&1
reg delete "HKCU\Software\Classes\Directory\shell\PhotoSort" /f >nul 2>&1
reg delete "HKCU\Software\Classes\Directory\Background\shell\PhotoSort" /f >nul 2>&1
reg delete "HKCU\Software\PhotoSort" /f >nul 2>&1
reg delete "HKLM\SOFTWARE\PhotoSort" /f >nul 2>&1

echo [5/5] Видалення локального сертифіката PhotoSort...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem Cert:\LocalMachine\Root, Cert:\LocalMachine\TrustedPublisher, Cert:\CurrentUser\Root, Cert:\CurrentUser\TrustedPublisher -ErrorAction SilentlyContinue | Where-Object { $_.Subject -like '*PhotoSort Local Code Signing*' } | ForEach-Object { Remove-Item -Path $_.PSPath -Force -ErrorAction SilentlyContinue }" >nul 2>&1

echo.
echo [Готово] PhotoSort повністю видалено з комп'ютера.
echo.
if "%SILENT%"=="0" pause
if "%RELOCATED%"=="1" (
    start "" /B cmd /c "timeout /t 1 /nobreak >nul & del /F /Q ""%~f0"" >nul 2>&1"
)
exit /b 0

:RemoveRegisteredDir
for /f "tokens=2,*" %%A in ('reg query "%~1" /v InstallLocation 2^>nul ^| findstr /I "InstallLocation"') do call :SafeRmdir "%%B"
for /f "tokens=2,*" %%A in ('reg query "%~1" /v "Inno Setup: App Path" 2^>nul ^| findstr /I "Inno Setup: App Path"') do call :SafeRmdir "%%B"
exit /b 0

:SafeRmdir
set "TARGET=%~1"
if not defined TARGET exit /b 0
if "%TARGET:~-1%"=="\" set "TARGET=%TARGET:~0,-1%"
if "%TARGET%"=="" exit /b 0
if "%TARGET:~2%"=="" exit /b 0
if exist "%TARGET%" (
    rmdir /S /Q "%TARGET%" >nul 2>&1
    if exist "%TARGET%" (
        timeout /t 1 /nobreak >nul
        rmdir /S /Q "%TARGET%" >nul 2>&1
    )
)
exit /b 0
