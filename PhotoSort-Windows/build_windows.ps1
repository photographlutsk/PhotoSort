param(
    [ValidateSet("auto", "x64", "arm64")]
    [string]$Arch = "auto",
    [switch]$SkipInstaller
)

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

$AppVersion = "1.2.0"

if ($Arch -eq "auto") {
    $procArch = "$($env:PROCESSOR_ARCHITEW6432)$($env:PROCESSOR_ARCHITECTURE)".ToUpperInvariant()
    if ($procArch -like "*ARM64*") {
        $Arch = "arm64"
    } else {
        $Arch = "x64"
    }
}

Write-Host "=== Збірка PhotoSort $AppVersion для Windows ($Arch) ==="

$pythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonCmd) {
    throw "Python 3 не знайдено. Встановіть Python 3.11+ з https://www.python.org/downloads/ та позначте 'Add python.exe to PATH'."
}

$pyMachine = & $pythonCmd.Source -c "import platform; print(platform.machine())"
Write-Host "Знайдено Python: $($pythonCmd.Source) (архітектура: $pyMachine)"
if ($Arch -eq "arm64" -and $pyMachine -notmatch "(?i)arm64|aarch64") {
    Write-Warning "УВАГА: Запущено x64 Python під емуляцією на ARM64 Windows. Для нативної збірки встановіть Python ARM64!"
}

$venvDir = ".venv-$Arch"
$venvPy = Join-Path $venvDir "Scripts\python.exe"
$venvPip = Join-Path $venvDir "Scripts\pip.exe"
$venvPyInstaller = Join-Path $venvDir "Scripts\pyinstaller.exe"

if (-not (Test-Path $venvPy)) {
    Write-Host "Створення віртуального середовища $venvDir..."
    & $pythonCmd.Source -m venv $venvDir
}

Write-Host "Встановлення основних залежностей..."
& $venvPy -m pip install --upgrade pip
& $venvPip install -r requirements.txt

Write-Host "Встановлення rawpy (для прямого декодування RAW)..."
& $venvPip install --only-binary=:all: -r requirements-raw.txt
if ($LASTEXITCODE -ne 0) {
    if ($Arch -eq "arm64") {
        Write-Warning "Попередньо зібраний wheel rawpy для Windows ARM64 не знайдено. Буде використано вбудований pure-Python парсер RAW прев'ю."
        $global:LASTEXITCODE = 0
    } else {
        Write-Warning "Не вдалося встановити бінарний wheel rawpy; спроба звичайного встановлення..."
        & $venvPip install -r requirements-raw.txt
    }
}

$pfxPath = Join-Path $PSScriptRoot "certs\PhotoSort-LocalCert.pfx"
$cerPath = Join-Path $PSScriptRoot "certs\PhotoSort-LocalCert.cer"
if (-not (Test-Path $pfxPath)) {
    Write-Host "PFX-сертифікат не знайдено. Генерація локального сертифіката..."
    & (Join-Path $PSScriptRoot "certs\generate_cert.ps1")
}

# 1. Збірка onedir (для інсталятора)
Write-Host "Збірка onedir (dist\$Arch\PhotoSort)..."
$env:PHOTOSORT_MODE = "onedir"
$env:PHOTOSORT_NAME = "PhotoSort"
$distArchDir = "dist\$Arch"
$buildArchDir = "build\$Arch-onedir"
& $venvPyInstaller --noconfirm --distpath $distArchDir --workpath $buildArchDir PhotoSort.spec
if ($LASTEXITCODE -ne 0) { throw "Помилка збірки onedir." }

# 2. Збірка onefile (портативний EXE)
$archTag = if ($Arch -eq "arm64") { "ARM64" } else { "x64-Intel-AMD" }
$portableName = "PhotoSort-$AppVersion-Portable-$archTag"
Write-Host "Збірка портативного EXE (dist\$portableName.exe)..."
$env:PHOTOSORT_MODE = "onefile"
$env:PHOTOSORT_NAME = $portableName
& $venvPyInstaller --noconfirm --distpath "dist" --workpath "build\$Arch-onefile" PhotoSort.spec
if ($LASTEXITCODE -ne 0) { throw "Помилка збірки portable EXE." }

# 3. Підписання EXE-файлів локальним сертифікатом
$onedirExe = Join-Path $PSScriptRoot "dist\$Arch\PhotoSort\PhotoSort.exe"
$portableExe = Join-Path $PSScriptRoot "dist\$portableName.exe"
& (Join-Path $PSScriptRoot "sign_windows.ps1") -TargetPaths @($onedirExe, $portableExe) -PfxPath $pfxPath

# 4. Копіюємо сертифікат та скрипт до папки інсталяторів
$installersDir = Join-Path $PSScriptRoot "dist\installers"
New-Item -ItemType Directory -Path $installersDir -Force | Out-Null
Copy-Item $cerPath (Join-Path $installersDir "PhotoSort-LocalCert.cer") -Force
Copy-Item (Join-Path $PSScriptRoot "certs\Install-Certificate.cmd") (Join-Path $installersDir "Install-Certificate.cmd") -Force
Copy-Item (Join-Path $PSScriptRoot "certs\Uninstall-Certificate.cmd") (Join-Path $installersDir "Uninstall-Certificate.cmd") -Force
Copy-Item (Join-Path $PSScriptRoot "Force-Uninstall-PhotoSort.bat") (Join-Path $installersDir "Force-Uninstall-PhotoSort.bat") -Force

# 5. Компіляція інсталятора Inno Setup (якщо встановлено)
if (-not $SkipInstaller) {
    $isccPaths = @(
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
    )
    $iscc = $isccPaths | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($iscc) {
        Write-Host "Збірка інсталятора Inno Setup ($Arch)..."
        & $iscc "/DAppVersion=$AppVersion" "/DArch=$Arch" "/DDistX64=dist\x64\PhotoSort" "/DDistArm64=dist\arm64\PhotoSort" "/DCertFile=certs\PhotoSort-LocalCert.cer" "installer.iss"
        if ($LASTEXITCODE -ne 0) { throw "Помилка компіляції Inno Setup." }
        $builtSetup = Get-ChildItem $installersDir -Filter "PhotoSort-$AppVersion-Setup-*.exe" | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($builtSetup) {
            & (Join-Path $PSScriptRoot "sign_windows.ps1") -TargetPaths @($builtSetup.FullName) -PfxPath $pfxPath
        }
    } else {
        Write-Warning "Inno Setup 6 не знайдено. Портативний EXE і папка onedir уже готові та підписані."
        Write-Warning "Щоб створити інсталятор Setup.exe, встановіть Inno Setup 6.3+ з https://jrsoftware.org/isdl.php"
    }
}

Write-Host ""
Write-Host "=== ГОТОВО! ==="
Write-Host "  Портативний EXE: $portableExe"
Write-Host "  Папка програми:  dist\$Arch\PhotoSort"
Write-Host "  Сертифікат:      $installersDir\PhotoSort-LocalCert.cer"
Write-Host "  Інсталятори:     $installersDir"
