@echo off
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-CimInstance Win32_Process | Where-Object { $_.Name -eq 'powershell.exe' -and $_.ProcessId -ne $PID -and $_.CommandLine -like '*-File*pet.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"
echo cc 桌寵已關閉。
timeout /t 2 >nul
exit /b 0
