import asyncio
import json
import os
import sys
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Optional, Set

from fastapi import Depends, FastAPI, HTTPException, WebSocket, WebSocketDisconnect, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.trustedhost import TrustedHostMiddleware
from fastapi.security import OAuth2PasswordBearer
from pydantic import BaseModel
from sqlalchemy import Column, DateTime, ForeignKey, Integer, String, UniqueConstraint, create_engine, select
from sqlalchemy.orm import DeclarativeBase, Mapped, Session, mapped_column, relationship
from passlib.context import CryptContext
import jwt

# Fix encoding for Windows console
if sys.platform == "win32":
    import codecs
    sys.stdout = codecs.getwriter("utf-8")(sys.stdout.detach())
    sys.stderr = codecs.getwriter("utf-8")(sys.stderr.detach())

# -------- Config --------
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
CONFIG_PATH = os.path.join(BASE_DIR, 'config.json')

if not os.path.exists(CONFIG_PATH):
    raise RuntimeError(f"Missing config.json at {CONFIG_PATH}")

with open(CONFIG_PATH, 'r', encoding='utf-8') as f:
    CONFIG = json.load(f)

JWT_SECRET = CONFIG.get('jwt_secret', 'CHANGE_ME_SUPER_SECRET')
JWT_ALG = 'HS256'
DB_PATH = os.path.join(os.path.dirname(BASE_DIR), CONFIG.get('database_path', 'backend/db.sqlite3'))
ALLOWED_ORIGINS = CONFIG.get('allow_origins', ['*'])
HOST = CONFIG.get('host', '0.0.0.0')
PORT = CONFIG.get('port', 8000)

# -------- Database --------

class Base(DeclarativeBase):
    pass

class User(Base):
    __tablename__ = 'users'
    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    email: Mapped[str] = mapped_column(String(255), unique=True, index=True)
    password_hash: Mapped[str] = mapped_column(String(255))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))

    servers: Mapped[List['Server']] = relationship(secondary='user_servers', back_populates='users')

class Server(Base):
    __tablename__ = 'servers'
    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    code: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    name: Mapped[Optional[str]] = mapped_column(String(255), nullable=True)
    online: Mapped[int] = mapped_column(Integer, default=0)
    last_seen: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)

    users: Mapped[List[User]] = relationship(secondary='user_servers', back_populates='servers')

class UserServer(Base):
    __tablename__ = 'user_servers'
    user_id: Mapped[int] = mapped_column(ForeignKey('users.id'), primary_key=True)
    server_id: Mapped[int] = mapped_column(ForeignKey('servers.id'), primary_key=True)
    __table_args__ = (
        UniqueConstraint('user_id', 'server_id', name='uq_user_server'),
    )

engine = create_engine(f'sqlite:///{DB_PATH}', echo=False, future=True, connect_args={'check_same_thread': False})
Base.metadata.create_all(engine)

pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")

# -------- Auth --------

oauth2_scheme = OAuth2PasswordBearer(tokenUrl="/auth/login")

class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"

class UserOut(BaseModel):
    id: int
    email: str

class AuthResponse(BaseModel):
    token: TokenResponse
    user: UserOut

class RegisterRequest(BaseModel):
    email: str
    password: str

class LoginRequest(BaseModel):
    email: str
    password: str

# -------- Server Schemas --------

class AddServerRequest(BaseModel):
    code: str

class ServerOut(BaseModel):
    id: int
    code: str
    name: Optional[str]
    online: bool
    last_seen: Optional[str]

# -------- Utils --------

def get_password_hash(password: str) -> str:
    return pwd_context.hash(password)

def verify_password(plain_password: str, password_hash: str) -> bool:
    return pwd_context.verify(plain_password, password_hash)

def create_access_token(data: dict, expires_delta: timedelta = timedelta(days=7)) -> str:
    to_encode = data.copy()
    expire = datetime.now(timezone.utc) + expires_delta
    to_encode.update({"exp": expire})
    encoded_jwt = jwt.encode(to_encode, JWT_SECRET, algorithm=JWT_ALG)
    return encoded_jwt

class DB:
    def __enter__(self) -> Session:
        self.sess = Session(engine)
        return self.sess
    def __exit__(self, exc_type, exc_val, exc_tb):
        self.sess.close()

async def get_current_user(token: str = Depends(oauth2_scheme)) -> User:
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALG])
        user_id: int = int(payload.get("sub"))
    except Exception:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid token")

    with DB() as db:
        user = db.get(User, user_id)
        if not user:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="User not found")
        return user

# -------- FastAPI App --------

app = FastAPI(title="Control Backend")

# Add debug middleware
@app.middleware("http")
async def debug_middleware(request, call_next):
    print(f"[DEBUG] Request: {request.method} {request.url}")
    print(f"[DEBUG] Headers: {dict(request.headers)}")
    response = await call_next(request)
    print(f"[DEBUG] Response: {response.status_code}")
    return response

app.add_middleware(
    CORSMiddleware,
    allow_origins=ALLOWED_ORIGINS,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# -------- REST Endpoints --------

@app.get('/health')
def health():
    return {"status": "ok"}

@app.post('/auth/register', response_model=AuthResponse)
def register(req: RegisterRequest):
    with DB() as db:
        existing = db.scalar(select(User).where(User.email == req.email.lower().strip()))
        if existing:
            raise HTTPException(status_code=400, detail="Email already registered")
        user = User(email=req.email.lower().strip(), password_hash=get_password_hash(req.password))
        db.add(user)
        db.commit()
        db.refresh(user)
        token = create_access_token({"sub": str(user.id)})
        return AuthResponse(token=TokenResponse(access_token=token), user=UserOut(id=user.id, email=user.email))

@app.post('/auth/login', response_model=AuthResponse)
def login(req: LoginRequest):
    with DB() as db:
        user = db.scalar(select(User).where(User.email == req.email.lower().strip()))
        if not user or not verify_password(req.password, user.password_hash):
            raise HTTPException(status_code=401, detail="Invalid credentials")
        token = create_access_token({"sub": str(user.id)})
        return AuthResponse(token=TokenResponse(access_token=token), user=UserOut(id=user.id, email=user.email))

@app.get('/client/servers', response_model=List[ServerOut])
def list_servers(current_user: User = Depends(get_current_user)):
    with DB() as db:
        db_user = db.get(User, current_user.id)
        db_user.servers  # load relationship
        out: List[ServerOut] = []
        for srv in db_user.servers:
            out.append(ServerOut(
                id=srv.id,
                code=srv.code,
                name=srv.name,
                online=bool(srv.online),
                last_seen=srv.last_seen.isoformat() if srv.last_seen else None
            ))
        return out

@app.post('/client/servers/add', response_model=ServerOut)
def add_server(req: AddServerRequest, current_user: User = Depends(get_current_user)):
    code = req.code.strip().upper()
    with DB() as db:
        srv = db.scalar(select(Server).where(Server.code == code))
        if not srv:
            srv = Server(code=code, name=None, online=0, last_seen=None)
            db.add(srv)
            db.commit()
            db.refresh(srv)
        # link
        link = db.get(User, current_user.id)
        if srv not in link.servers:
            link.servers.append(srv)
            db.add(link)
            db.commit()
        return ServerOut(
            id=srv.id,
            code=srv.code,
            name=srv.name,
            online=bool(srv.online),
            last_seen=srv.last_seen.isoformat() if srv.last_seen else None
        )

@app.get('/client/servers/{server_id}', response_model=ServerOut)
def get_server(server_id: int, current_user: User = Depends(get_current_user)):
    with DB() as db:
        srv = db.get(Server, server_id)
        if not srv:
            raise HTTPException(status_code=404, detail="Server not found")
        # ensure access
        user = db.get(User, current_user.id)
        if srv not in user.servers:
            raise HTTPException(status_code=403, detail="Access denied")
        return ServerOut(
            id=srv.id,
            code=srv.code,
            name=srv.name,
            online=bool(srv.online),
            last_seen=srv.last_seen.isoformat() if srv.last_seen else None
        )

@app.delete('/client/servers/{server_id}')
def remove_server(server_id: int, current_user: User = Depends(get_current_user)):
    print(f"[DEBUG] DELETE request for server_id: {server_id}, user: {current_user.email}")
    with DB() as db:
        srv = db.get(Server, server_id)
        if not srv:
            print(f"[DEBUG] Server {server_id} not found")
            raise HTTPException(status_code=404, detail="Server not found")
        user = db.get(User, current_user.id)
        if srv not in user.servers:
            print(f"[DEBUG] User {current_user.email} has no access to server {server_id}")
            raise HTTPException(status_code=403, detail="Access denied")
        # Remove server from user's list
        user.servers.remove(srv)
        db.add(user)
        db.commit()
        print(f"[DEBUG] Server {server_id} removed successfully from user {current_user.email}")
        return {"message": "Server removed successfully"}

@app.options('/client/servers/{server_id}')
def options_remove_server(server_id: int):
    return {"message": "OK"}

# -------- WebSocket Managers --------

class ConnectionManager:
    def __init__(self):
        # code -> agent websocket
        self.agent_ws: Dict[str, WebSocket] = {}
        # server_id -> set of client websockets
        self.client_ws: Dict[int, Set[WebSocket]] = {}
        self.lock = asyncio.Lock()

    async def set_agent(self, code: str, ws: WebSocket):
        async with self.lock:
            self.agent_ws[code] = ws

    async def remove_agent(self, code: str):
        async with self.lock:
            self.agent_ws.pop(code, None)

    async def get_agent(self, code: str) -> Optional[WebSocket]:
        async with self.lock:
            return self.agent_ws.get(code)

    async def add_client(self, server_id: int, ws: WebSocket):
        async with self.lock:
            self.client_ws.setdefault(server_id, set()).add(ws)

    async def remove_client(self, server_id: int, ws: WebSocket):
        async with self.lock:
            conns = self.client_ws.get(server_id)
            if conns and ws in conns:
                conns.remove(ws)
            if conns and len(conns) == 0:
                self.client_ws.pop(server_id, None)

    async def broadcast_to_clients(self, server_id: int, message: dict):
        async with self.lock:
            targets = list(self.client_ws.get(server_id, set()))
        for ws in targets:
            try:
                await ws.send_json(message)
            except Exception:
                # ignore errors
                pass

manager = ConnectionManager()

# Helper: map code to server_id

def upsert_server_by_code(code: str, name: Optional[str] = None) -> Server:
    with DB() as db:
        srv = db.scalar(select(Server).where(Server.code == code))
        if not srv:
            srv = Server(code=code, name=name, online=0)
            db.add(srv)
            db.commit()
            db.refresh(srv)
            print(f"[DEBUG] Created new server: ID={srv.id}, code={srv.code}")
        else:
            if name and not srv.name:
                srv.name = name
                db.add(srv)
                db.commit()
            print(f"[DEBUG] Found existing server: ID={srv.id}, code={srv.code}")
        return srv

# -------- WebSockets --------

@app.websocket('/test')
async def test_ws(websocket: WebSocket):
    print("[DEBUG] Test WebSocket connection")
    await websocket.accept()
    await websocket.send_text("Hello WebSocket!")
    await websocket.close()

@app.websocket('/agent/ws/{code}')
async def agent_ws(websocket: WebSocket, code: str):
    print(f"[DEBUG] Agent WebSocket connection attempt for code: {code}")
    await websocket.accept()
    print(f"[DEBUG] Agent WebSocket accepted for code: {code}")
    
    code = code.strip().upper()
    # ensure server exists
    srv = upsert_server_by_code(code)
    print(f"[DEBUG] Server upserted: {srv.id}, code: {srv.code}")
    
    with DB() as db:
        srv_db = db.get(Server, srv.id)
        srv_db.online = 1
        srv_db.last_seen = datetime.now(timezone.utc)
        db.add(srv_db)
        db.commit()
    
    await manager.set_agent(code, websocket)

    # Notify clients server came online
    await manager.broadcast_to_clients(srv.id, {
        "type": "status",
        "payload": {"online": True, "server_id": srv.id}
    })

    try:
        while True:
            data = await websocket.receive_json()
            mtype = data.get('type')
            payload = data.get('payload', {})
            if mtype == 'hello':
                # optional name
                name = payload.get('name')
                if name:
                    with DB() as db:
                        s = db.get(Server, srv.id)
                        s.name = name
                        s.last_seen = datetime.now(timezone.utc)
                        db.add(s)
                        db.commit()
                continue
            if mtype == 'metrics':
                with DB() as db:
                    s = db.get(Server, srv.id)
                    s.last_seen = datetime.now(timezone.utc)
                    db.add(s)
                    db.commit()
                await manager.broadcast_to_clients(srv.id, {
                    "type": "metrics",
                    "payload": payload
                })
            elif mtype == 'term_out':
                await manager.broadcast_to_clients(srv.id, {
                    "type": "term_out",
                    "payload": payload
                })
            else:
                # Pass-through: forward any other messages from agent to clients
                try:
                    await manager.broadcast_to_clients(srv.id, data)
                except Exception:
                    pass
    except WebSocketDisconnect:
        pass
    except Exception as e:
        print(f"[DEBUG] Agent WebSocket error: {e}")
    except Exception as e:
        print(f"[DEBUG] Agent WebSocket outer error: {e}")
    finally:
        await manager.remove_agent(code)
        with DB() as db:
            s = db.scalar(select(Server).where(Server.code == code))
            if s:
                s.online = 0
                s.last_seen = datetime.now(timezone.utc)
                db.add(s)
                db.commit()
                await manager.broadcast_to_clients(s.id, {
                    "type": "status",
                    "payload": {"online": False, "server_id": s.id}
                })

@app.websocket('/client/ws/{server_id}')
async def client_ws(websocket: WebSocket, server_id: int):
    # Expect token in query: ?token=...
    token = websocket.query_params.get('token')
    if not token:
        await websocket.close(code=status.WS_1008_POLICY_VIOLATION)
        return
    # Validate token and access
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALG])
        user_id: int = int(payload.get("sub"))
    except Exception:
        await websocket.close(code=status.WS_1008_POLICY_VIOLATION)
        return

    with DB() as db:
        srv = db.get(Server, server_id)
        if not srv:
            await websocket.close(code=status.WS_1008_POLICY_VIOLATION)
            return
        user = db.get(User, user_id)
        if srv not in user.servers:
            await websocket.close(code=status.WS_1008_POLICY_VIOLATION)
            return
    await websocket.accept()
    await manager.add_client(server_id, websocket)
    # send initial status
    with DB() as db:
        srv = db.get(Server, server_id)
        await websocket.send_json({
            "type": "status",
            "payload": {"online": bool(srv.online), "server_id": server_id}
        })

    try:
        while True:
            data = await websocket.receive_json()
            # Forward any client message to agent as-is. Agent decides what to do.
            with DB() as db:
                srv = db.get(Server, server_id)
                code = srv.code
            print(f"[DEBUG] Forwarding message to agent with code: {code}, message: {data}")
            agent = await manager.get_agent(code)
            if agent:
                try:
                    await agent.send_json(data)
                    print(f"[DEBUG] Message sent to agent successfully")
                except Exception as e:
                    print(f"[DEBUG] Failed to send message to agent: {e}")
            else:
                print(f"[DEBUG] No agent found for code: {code}")
    except WebSocketDisconnect:
        pass
    finally:
        await manager.remove_client(server_id, websocket)

if __name__ == "__main__":
    import uvicorn
    # Print registered routes after all endpoints are defined
    print("[DEBUG] Registered routes:")
    for route in app.routes:
        print(f"  {route.methods if hasattr(route, 'methods') else 'WS'} {route.path}")
    uvicorn.run(app, host=HOST, port=PORT, log_level="debug", access_log=True)
