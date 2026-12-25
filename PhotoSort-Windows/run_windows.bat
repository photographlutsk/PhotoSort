@echo off
chcp 65001 >nul
cd /d "%~dp0"

where python >nul 2>&1
if errorlevel 1 (
    echo [Помилка] Python 3 не знайдено. Встановіть Python 3.11+ з https://www.python.org/downloads/
    echo Обов'язково поставте галочку "Add python.exe to PATH".
    pause
    exit /b 1
)

if not exist ".venv\Scripts\python.exe" (
    echo Створення віртуального середовища...
    python -m venv .venv
)

echo Перевірка та встановлення бібліотек...
.venv\Scripts\python.exe -m pip install --upgrade pip >nul
.venv\Scripts\pip.exe install -r requirements.txt
.venv\Scripts\pip.exe install --only-binary=:all: -r requirements-raw.txt >nul 2>&1 || echo [Інфо] rawpy недоступний для цієї архітектури — використано вбудований парсер RAW прев'ю.

echo Запуск PhotoSort для Windows...
start "" .venv\Scripts\pythonw.exe photosort_win.py
