@echo off
cd /d "%~dp0Application"
python main.py
if errorlevel 1 pause
