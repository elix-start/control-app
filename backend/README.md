# Control Backend

FastAPI backend providing:

- Auth (register/login) with JWT
- Servers registry (link server by code)
- WebSockets:
  - Agent: `/agent/ws/{code}` for server agents
  - Client: `/client/ws/{server_id}?token=...` for app clients

## Config

`backend/config.json`:

```
{
  "jwt_secret": "CHANGE_ME_SUPER_SECRET",
  "database_path": "backend/db.sqlite3",
  "host": "127.0.0.1",
  "port": 8000,
  "allow_origins": ["*"]
}
```

## Run

```
python -m venv .venv
.venv\\Scripts\\pip install -r backend/requirements.txt
.venv\\Scripts\\python backend/backend.py
```

Или через uvicorn:
```
.venv\\Scripts\\uvicorn backend.backend:app --host 0.0.0.0 --port 8000 --reload
```

Health check: `GET http://127.0.0.1:8000/health`
