@echo off
echo Starting Control App - Full Stack
echo ===================================

REM Start Backend
echo Starting Backend...
start "Backend" cmd /k "cd /d %~dp0backend && .venv\Scripts\python backend.py"

REM Wait a bit for backend to start
timeout /t 3 /nobreak >nul

REM Start Server Agent
echo Starting Server Agent...
start "Server Agent" cmd /k "cd /d %~dp0server && .venv\Scripts\python server.py"

REM Wait a bit for server to start
timeout /t 3 /nobreak >nul

REM Start Flutter Web and open Chrome
echo Starting Flutter Web...
start "Flutter Web" cmd /k "cd /d %~dp0 && flutter run -d chrome --web-port=8080"

echo All services started!
echo - Backend: http://localhost:8000
echo - Flutter Web: http://localhost:8080
echo - Server Agent: Check console for server code
pause
