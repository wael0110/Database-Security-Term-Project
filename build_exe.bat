@echo off
setlocal
cd /d "%~dp0Application"
python -m pip install --upgrade pyinstaller pyodbc
python -m PyInstaller --noconfirm --clean --onefile --windowed --name SRMS main.py
if errorlevel 1 (
  echo Build failed. Check the messages above.
  pause
  exit /b 1
)
echo.
echo EXE created at Application\dist\SRMS.exe
pause
