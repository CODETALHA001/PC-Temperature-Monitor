@echo off
title Otomatik baslatmayi kaldir
net session >nul 2>&1
if %errorlevel% neq 0 (
  powershell -Command "Start-Process '%~f0' -Verb RunAs"
  exit /b
)
schtasks /Delete /TN "PCSicaklikIzleyici" /F
echo Kaldirildi.
pause
