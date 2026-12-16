@echo off
title Windows ile birlikte baslat
net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Yonetici izni isteniyor...
  powershell -Command "Start-Process '%~f0' -Verb RunAs"
  exit /b
)
schtasks /Create /TN "PCSicaklikIzleyici" /TR "powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%~dp0SicaklikIzleyici.ps1\" -Gizli" /SC ONLOGON /RL HIGHEST /F
echo.
echo Tamam. Bilgisayar acilinca izleyici arka planda kendiliginden baslayacak.
pause
