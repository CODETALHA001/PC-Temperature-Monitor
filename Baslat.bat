@echo off
title PC Sicaklik Izleyici
cd /d "%~dp0"
start "" powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0SicaklikIzleyici.ps1"
