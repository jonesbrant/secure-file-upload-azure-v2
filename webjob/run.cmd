@echo off
cd /d "%HOME%\site\wwwroot"
node maintenance.js
exit /b %errorlevel%
