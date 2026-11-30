@echo off
rem Keeps running and opens the run report every time you log out of WoW: Forever.
rem If WoW is not in a standard folder, add:  -WowPath "D:\Your\World of Warcraft"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build-report.ps1" -Watch %*
