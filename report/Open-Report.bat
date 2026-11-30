@echo off
rem Builds the run report once from your latest SavedVariables and opens it.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build-report.ps1" %*
