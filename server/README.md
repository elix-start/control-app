# Server Agent

Python agent that connects to the backend via WebSocket, periodically sends metrics, and executes terminal commands sent from the client app.

## Config

`server/config.json`

- `backend_url`: HTTP base URL of the backend (will be converted to ws).
- `server_name`: Friendly name (shown in the app).
- `server_code`: First run leaves it empty; the agent will generate and persist a stable code here.

## Run

```
python -m venv .venv
.venv\\Scripts\\pip install -r server/requirements.txt
.venv\\Scripts\\python server/server.py
```

The agent prints the server code on startup and keeps reconnecting if the backend is down.
