@echo off
title LibreHardwareMonitor Kur
echo CPU ve ekran karti sicakligi icin LibreHardwareMonitor kuruluyor...
winget install --id LibreHardwareMonitor.LibreHardwareMonitor -e --accept-package-agreements --accept-source-agreements
echo.
echo Kurulum bitti. LibreHardwareMonitor'u bir kez ac, Options menusunden
echo "Run On Windows Startup" ve "Start Minimized" secenegini isaretle.
pause
