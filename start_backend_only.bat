@echo off
echo Starting Control App - Backend Only
echo ====================================

REM Start Backend
echo Starting Backend...
start "Backend" cmd /k "cd /d %~dp0backend && .venv\Scripts\python backend.py"

REM Wait a bit for backend to start
timeout /t 3 /nobreak >nul

REM Start Server Agent
echo Starting Server Agent...
start "Server Agent" cmd /k "cd /d %~dp0server && .venv\Scripts\python server.py"

echo Backend services started!
echo - Backend: http://localhost:8000
echo - Server Agent: Check console for server code
echo.
echo Use mobile app or web browser to connect to http://localhost:8000
pause
