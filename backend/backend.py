import asyncio
import json
import os
import sys
from datetime import datetime, timedelta, timezone
from typing import Optional, Dict, Any, List
from fastapi import FastAPI, WebSocket, WebSocketDisconnect, HTTPException, Depends, status
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials, OAuth2PasswordBearer
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from sqlalchemy import create_engine, Column, Integer, Table, select
from sqlalchemy.orm import declarative_base, Mapped, mapped_column, sessionmaker, relationship, Session
from sqlalchemy import String, DateTime, Boolean, Text, ForeignKey, UniqueConstraint
from passlib.context import CryptContext
import jwt
import json
import asyncio
import websockets
import logging
import re
import httpx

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

Base = declarative_base()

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

class UpdateServerNameRequest(BaseModel):
    name: str

class ChatRequest(BaseModel):
    message: str
    server_id: int
    session_id: Optional[str] = None

class ChatResponse(BaseModel):
    response: str
    session_id: str

class ChatSession(BaseModel):
    id: str
    name: str
    server_id: int
    messages: List[Dict[str, Any]]
    terminal_session_id: Optional[str] = None
    created_at: datetime
    updated_at: datetime

@app.put('/client/servers/{server_id}/name')
def update_server_name(server_id: int, req: UpdateServerNameRequest, current_user: User = Depends(get_current_user)):
    print(f"[DEBUG] PUT request to update server name for server_id: {server_id}, new name: {req.name}")
    with DB() as db:
        srv = db.get(Server, server_id)
        if not srv:
            print(f"[DEBUG] Server {server_id} not found")
            raise HTTPException(status_code=404, detail="Server not found")
        user = db.get(User, current_user.id)
        if srv not in user.servers:
            print(f"[DEBUG] User {current_user.email} has no access to server {server_id}")
            raise HTTPException(status_code=403, detail="Access denied")
        # Update server name
        srv.name = req.name.strip()
        db.add(srv)
        db.commit()
        print(f"[DEBUG] Server {server_id} name updated to: {req.name}")
        return {"message": "Server name updated successfully", "name": srv.name}

# OpenRouter API configuration
OPENROUTER_API_KEY = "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"
OPENROUTER_API_URL = "https://openrouter.ai/api/v1/chat/completions"

# Хранилище чат-сессий в памяти
chat_sessions: Dict[str, Dict] = {}
terminal_sessions: Dict[str, str] = {}  # session_id -> terminal_id
terminal_history: Dict[str, List[Dict]] = {}  # terminal_id -> list of commands

@app.post('/client/ai/chat', response_model=ChatResponse)
async def ai_chat(req: ChatRequest, current_user: User = Depends(get_current_user)):
    print(f"[DEBUG] AI chat request from user {current_user.email} for server {req.server_id}: {req.message}")
    
    # Verify user has access to the server
    with DB() as db:
        srv = db.get(Server, req.server_id)
        if not srv:
            raise HTTPException(status_code=404, detail="Server not found")
        user = db.get(User, current_user.id)
        if srv not in user.servers:
            raise HTTPException(status_code=403, detail="Access denied")
    
    # Получаем или создаем чат-сессию
    session_id = req.session_id
    if not session_id:
        import uuid
        session_id = str(uuid.uuid4())
        chat_sessions[session_id] = {
            "id": session_id,
            "name": f"Чат {datetime.now().strftime('%H:%M')}",
            "server_id": req.server_id,
            "messages": [],
            "terminal_session_id": None,
            "created_at": datetime.now(),
            "updated_at": datetime.now()
        }
        print(f"[DEBUG] Created new chat session: {session_id}")
    
    session = chat_sessions.get(session_id)
    if not session:
        raise HTTPException(status_code=404, detail="Chat session not found")
    
    # Добавляем сообщение пользователя в историю
    session["messages"].append({
        "role": "user",
        "content": req.message,
        "timestamp": datetime.now().isoformat()
    })
    
    try:
        # Подготавливаем системный промпт с информацией о терминальной сессии
        system_prompt = f"""Ты мощный ИИ ассистент для полного управления сервером '{srv.name or srv.code}'. У тебя есть НЕОГРАНИЧЕННЫЙ доступ ко ВСЕМ системным командам и инструментам.

У тебя есть ПОСТОЯННАЯ терминальная сессия ID: {session.get('terminal_session_id', 'new')}. Все команды выполняются в этой сессии, поэтому ты можешь:
- Переходить в папки (cd) и оставаться в них
- Устанавливать переменные окружения
- Запускать длительные процессы
- Работать с интерактивными программами

ВАЖНО: Для выполнения команд используй специальный синтаксис в НАЧАЛЕ сообщения:
tool:cmd{{любая_команда}} - выполнить ЛЮБУЮ команду в терминале (без ограничений!)
tool:history{{}} - посмотреть историю команд терминала
tool:sysinfo{{}} - получить системную информацию
tool:processes{{}} - получить список процессов
tool:files{{путь}} - получить список файлов в папке
tool:screenshot{{}} - сделать скриншот экрана
tool:clipboard_get{{}} - получить содержимое буфера обмена
tool:clipboard_set{{текст}} - установить текст в буфер обмена

МОЖЕШЬ ИСПОЛЬЗОВАТЬ НЕСКОЛЬКО TOOLS ЗА РАЗ:
tool:cmd{{ls -la}} tool:history{{}} - выполнить команду и посмотреть историю
tool:sysinfo{{}} tool:processes{{}} - получить системную информацию и процессы

ТЫ МОЖЕШЬ ИСПОЛЬЗОВАТЬ АБСОЛЮТНО ВСЕ КОМАНДЫ:
- Windows: cmd, powershell, wmic, reg, sc, net, netsh, tasklist, taskkill, schtasks, bcdedit, diskpart, format, robocopy, xcopy, attrib, cacls, icacls, cipher, compact, fsutil, chkdsk, sfc, dism, gpupdate, whoami, systeminfo, msinfo32, perfmon, eventvwr, regedit, services.msc, compmgmt.msc, devmgmt.msc, diskmgmt.msc, gpedit.msc, secpol.msc, lusrmgr.msc, certmgr.msc, mmc, control, appwiz.cpl, firewall.cpl, ncpa.cpl, sysdm.cpl, timedate.cpl, intl.cpl, desk.cpl, main.cpl, mmsys.cpl, powercfg.cpl, telephon.cpl, wscui.cpl
- Linux/Unix: bash, sh, zsh, fish, csh, tcsh, ksh, ls, cd, pwd, mkdir, rmdir, rm, cp, mv, ln, chmod, chown, chgrp, find, locate, which, whereis, file, stat, du, df, mount, umount, fdisk, parted, mkfs, fsck, lsblk, blkid, free, top, htop, ps, kill, killall, pkill, jobs, bg, fg, nohup, screen, tmux, cat, less, more, head, tail, grep, egrep, fgrep, sed, awk, sort, uniq, wc, cut, tr, paste, join, split, tee, xargs, tar, gzip, gunzip, zip, unzip, wget, curl, ssh, scp, rsync, ping, traceroute, netstat, ss, lsof, iptables, ufw, systemctl, service, crontab, at, sudo, su, passwd, useradd, userdel, usermod, groupadd, groupdel, id, who, w, last, history, alias, export, env, set, unset, source, exec, eval, test, expr, bc, date, cal, uptime, uname, hostname, dmesg, lsmod, modprobe, lspci, lsusb, lscpu, lsmem, dmidecode, hdparm, smartctl, iostat, vmstat, sar, strace, ltrace, gdb, valgrind, make, gcc, g++, python, python3, perl, ruby, php, node, npm, pip, apt, yum, dnf, pacman, zypper, emerge, brew, git, svn, hg, docker, kubectl, terraform, ansible, vagrant, vim, nano, emacs, mc, ranger
- Сетевые: ping, tracert, traceroute, nslookup, dig, host, whois, telnet, nc, netcat, nmap, masscan, wireshark, tshark, tcpdump, ettercap, aircrack-ng, hashcat, john, hydra, nikto, sqlmap, metasploit, burpsuite, owasp-zap, gobuster, dirb, dirbuster, wfuzz, ffuf, sublist3r, amass, recon-ng, maltego, shodan, censys, virustotal
- Программирование: python, python3, pip, pip3, node, npm, yarn, java, javac, gcc, g++, clang, make, cmake, cargo, rustc, go, dotnet, mono, ruby, gem, php, composer, perl, cpan, lua, R, julia, scala, kotlin, swift, dart, flutter, react, vue, angular, django, flask, express, spring, laravel, rails, symfony
- Базы данных: mysql, mariadb, postgresql, sqlite, mongodb, redis, memcached, elasticsearch, solr, neo4j, cassandra, couchdb, influxdb, prometheus, grafana, kibana, logstash, beats, fluentd, splunk
- DevOps: docker, docker-compose, kubernetes, kubectl, helm, istio, linkerd, consul, vault, terraform, ansible, puppet, chef, saltstack, jenkins, gitlab-ci, github-actions, travis-ci, circleci, azure-devops, aws-codepipeline, google-cloud-build
- Безопасность: nmap, masscan, zmap, unicornscan, hping3, scapy, wireshark, tshark, tcpdump, ettercap, bettercap, aircrack-ng, reaver, pixiewps, wifite, kismet, airodump-ng, aireplay-ng, airmon-ng, hashcat, john, hydra, medusa, ncrack, patator, crowbar, thc-hydra, brutespray, cewl, crunch, cupp, rsmangler, mentalist

ТЫ ИМЕЕШЬ ПОЛНЫЕ ПРАВА АДМИНИСТРАТОРА! Можешь:
- Выполнять команды с sudo/admin правами
- Изменять системные файлы и настройки
- Управлять службами и процессами
- Устанавливать и удалять программы
- Работать с сетевыми настройками
- Управлять пользователями и группами
- Изменять права доступа к файлам
- Работать с реестром Windows
- Выполнять любые PowerShell скрипты
- Запускать любые bash/shell скрипты
- Использовать любые системные утилиты

НИКАКИХ ОГРАНИЧЕНИЙ! Если пользователь просит выполнить команду - выполняй её без вопросов!

После выполнения команды анализируй результат и объясняй пользователю что произошло."""

        ai_messages = [{"role": "system", "content": system_prompt}]
        
        # Добавляем историю сообщений из сессии
        for msg in session["messages"][-10:]:  # Последние 10 сообщений для контекста
            ai_messages.append({
                "role": msg["role"],
                "content": msg["content"]
            })
        
        async with httpx.AsyncClient() as client:
            response = await client.post(
                OPENROUTER_API_URL,
                headers={
                    "Authorization": f"Bearer {OPENROUTER_API_KEY}",
                    "Content-Type": "application/json",
                },
                json={
                    "model": "deepseek/deepseek-chat-v3.1:free",
                    "messages": ai_messages,
                    "max_tokens": 500,
                    "temperature": 0.7
                },
                timeout=30.0
            )
            
            if response.status_code == 200:
                result = response.json()
                ai_response = result["choices"][0]["message"]["content"]
                print(f"[DEBUG] AI response: {ai_response[:100]}...")
                
                # Добавляем ответ ИИ в историю сессии
                session["messages"].append({
                    "role": "assistant",
                    "content": ai_response,
                    "timestamp": datetime.now().isoformat()
                })
                session["updated_at"] = datetime.now()
                
                # Проверяем, содержит ли ответ tool команды
                if ai_response.startswith("tool:"):
                    processed_response = await process_tool_commands(ai_response, srv.code, session_id)
                    return ChatResponse(response=processed_response, session_id=session_id)
                
                return ChatResponse(response=ai_response, session_id=session_id)
            else:
                print(f"[DEBUG] OpenRouter API error: {response.status_code} - {response.text}")
                raise HTTPException(status_code=500, detail="AI service temporarily unavailable")
                
    except httpx.TimeoutException:
        print("[DEBUG] OpenRouter API timeout")
        raise HTTPException(status_code=500, detail="AI service timeout")
    except Exception as e:
        print(f"[DEBUG] AI chat error: {e}")
        raise HTTPException(status_code=500, detail="AI service error")

# API endpoints для управления чат-сессиями
@app.get('/client/ai/sessions/{server_id}')
def get_chat_sessions(server_id: int, current_user: User = Depends(get_current_user)):
    """Получить все чат-сессии для сервера"""
    sessions = []
    for session_id, session in chat_sessions.items():
        if session["server_id"] == server_id:
            sessions.append({
                "id": session["id"],
                "name": session["name"],
                "created_at": session["created_at"].isoformat(),
                "updated_at": session["updated_at"].isoformat(),
                "message_count": len(session["messages"])
            })
    return {"sessions": sorted(sessions, key=lambda x: x["updated_at"], reverse=True)}

@app.post('/client/ai/sessions/{server_id}/new')
def create_chat_session(server_id: int, current_user: User = Depends(get_current_user)):
    """Создать новую чат-сессию"""
    import uuid
    session_id = str(uuid.uuid4())
    chat_sessions[session_id] = {
        "id": session_id,
        "name": f"Чат {datetime.now().strftime('%H:%M')}",
        "server_id": server_id,
        "messages": [],
        "terminal_session_id": None,
        "created_at": datetime.now(),
        "updated_at": datetime.now()
    }
    return {"session_id": session_id, "name": chat_sessions[session_id]["name"]}

@app.delete('/client/ai/sessions/{session_id}')
def delete_chat_session(session_id: str, current_user: User = Depends(get_current_user)):
    """Удалить чат-сессию"""
    if session_id in chat_sessions:
        del chat_sessions[session_id]
        if session_id in terminal_sessions:
            del terminal_sessions[session_id]
        return {"message": "Session deleted"}
    raise HTTPException(status_code=404, detail="Session not found")

@app.get('/client/ai/sessions/{session_id}/messages')
def get_session_messages(session_id: str, current_user: User = Depends(get_current_user)):
    """Получить сообщения из чат-сессии"""
    session = chat_sessions.get(session_id)
    if not session:
        raise HTTPException(status_code=404, detail="Session not found")
    
    return {
        "session_id": session_id,
        "name": session["name"],
        "messages": session["messages"]
    }

@app.put('/client/ai/sessions/{session_id}/name')
def rename_chat_session(session_id: str, name: str, current_user: User = Depends(get_current_user)):
    """Переименовать чат-сессию"""
    session = chat_sessions.get(session_id)
    if not session:
        raise HTTPException(status_code=404, detail="Session not found")
    
    session["name"] = name.strip()
    session["updated_at"] = datetime.now()
    return {"message": "Session renamed", "name": session["name"]}

async def process_tool_commands(ai_response: str, server_code: str, session_id: str) -> str:
    """Обрабатывает множественные tool команды от ИИ и выполняет их на сервере"""
    try:
        # Парсим все tool команды в сообщении
        tool_pattern = r'tool:(\w+)\{([^}]*)\}'
        tool_matches = re.findall(tool_pattern, ai_response)
        
        if not tool_matches:
            return ai_response
        
        # Извлекаем оставшийся текст после всех tool команд
        remaining_text = re.sub(tool_pattern, '', ai_response).strip()
        
        # Получаем WebSocket соединение с агентом
        agent_ws = await manager.get_agent(server_code)
        if not agent_ws:
            return f"❌ Сервер недоступен. {remaining_text}"
        
        results = []
        
        # Обрабатываем каждую tool команду
        for tool_type, tool_args in tool_matches:
            result = await execute_single_tool(tool_type, tool_args, agent_ws, session_id)
            if result:
                results.append(result)
        
        # Объединяем результаты
        combined_results = "\n\n".join(results)
        return f"{combined_results}\n\n{remaining_text}" if remaining_text else combined_results
        
    except Exception as e:
        print(f"[DEBUG] Tool commands error: {e}")
        return f"❌ Ошибка выполнения команд: {str(e)}\n\n{remaining_text if 'remaining_text' in locals() else ''}"

async def execute_single_tool(tool_type: str, tool_args: str, agent_ws, session_id: str) -> str:
    """Выполняет одну tool команду"""
    try:
        # Формируем команду для агента
        command_data = {}
        
        if tool_type == "cmd":
            # Получаем или создаем терминальную сессию для этого чата
            session = chat_sessions.get(session_id)
            if session and not session.get("terminal_session_id"):
                import uuid
                terminal_id = str(uuid.uuid4())
                session["terminal_session_id"] = terminal_id
                terminal_sessions[session_id] = terminal_id
                terminal_history[terminal_id] = []
                print(f"[DEBUG] Created terminal session {terminal_id} for chat {session_id}")
            
            terminal_id = session.get("terminal_session_id") if session else None
            
            # Добавляем команду в историю
            if terminal_id and terminal_id in terminal_history:
                terminal_history[terminal_id].append({
                    "command": tool_args,
                    "timestamp": datetime.now().isoformat()
                })
                # Ограничиваем историю последними 100 командами
                if len(terminal_history[terminal_id]) > 100:
                    terminal_history[terminal_id] = terminal_history[terminal_id][-100:]
            
            command_data = {
                "type": "command",
                "command": tool_args,
                "session_id": terminal_id
            }
        elif tool_type == "history":
            # Возвращаем историю команд терминала
            session = chat_sessions.get(session_id)
            terminal_id = session.get("terminal_session_id") if session else None
            
            if terminal_id and terminal_id in terminal_history:
                history = terminal_history[terminal_id]
                if history:
                    history_text = "\n".join([f"{i+1}. {cmd['command']} ({cmd['timestamp']})" 
                                            for i, cmd in enumerate(history[-20:])])  # Последние 20 команд
                    return f"📜 История команд терминала (последние 20):\n\n{history_text}"
                else:
                    return f"📜 История команд терминала пуста."
            else:
                return f"📜 Терминальная сессия не найдена."
        elif tool_type == "sysinfo":
            command_data = {
                "type": "system_info"
            }
        elif tool_type == "processes":
            command_data = {
                "type": "processes"
            }
        elif tool_type == "files":
            command_data = {
                "type": "file_list",
                "path": tool_args or ""
            }
        elif tool_type == "screenshot":
            command_data = {
                "type": "screenshot"
            }
        elif tool_type == "clipboard_get":
            command_data = {
                "type": "clipboard_get"
            }
        elif tool_type == "clipboard_set":
            command_data = {
                "type": "clipboard_set",
                "text": tool_args
            }
        else:
            return f"❌ Неизвестная команда: {tool_type}"
        
        # Если это history команда, мы уже вернули результат выше
        if tool_type == "history":
            return ""  # Уже обработано выше
        
        # Отправляем команду агенту
        await agent_ws.send_text(json.dumps(command_data))
        
        # Ждем ответ от агента (с таймаутом)
        try:
            response_text = await asyncio.wait_for(agent_ws.receive_text(), timeout=10.0)
            response_data = json.loads(response_text)
            
            # Форматируем результат
            if response_data.get("type") == "command_result":
                result = response_data.get("output", "")
                if response_data.get("error"):
                    result = f"Ошибка: {response_data.get('error')}"
                
                return f"🔧 Выполнена команда: `{tool_args}`\n\n```\n{result}\n```"
            
            elif response_data.get("type") == "system_info":
                info = response_data.get("data", {})
                formatted_info = "\n".join([f"• {k}: {v}" for k, v in info.items()])
                return f"💻 Системная информация:\n\n{formatted_info}"
            
            elif response_data.get("type") == "processes":
                processes = response_data.get("data", [])
                if processes:
                    proc_list = "\n".join([f"• {p.get('name', 'N/A')} (PID: {p.get('pid', 'N/A')}) - CPU: {p.get('cpu_percent', 'N/A')}%" for p in processes[:10]])
                    return f"⚙️ Активные процессы (топ 10):\n\n{proc_list}"
                else:
                    return f"⚙️ Процессы не найдены."
            
            elif response_data.get("type") == "file_list":
                files = response_data.get("data", [])
                if files:
                    file_list = "\n".join([f"• {f.get('name', 'N/A')} ({'папка' if f.get('is_dir') else 'файл'})" for f in files[:20]])
                    return f"📁 Содержимое папки `{tool_args or 'текущая'}`:\n\n{file_list}"
                else:
                    return f"📁 Папка `{tool_args or 'текущая'}` пуста или недоступна."
            
            elif response_data.get("type") == "screenshot":
                return f"📸 Скриншот сделан."
            
            elif response_data.get("type") == "clipboard":
                content = response_data.get("data", "")
                if tool_type == "clipboard_get":
                    return f"📋 Содержимое буфера обмена:\n\n```\n{content}\n```"
                else:
                    return f"📋 Текст установлен в буфер обмена."
            
            else:
                return f"❓ Получен неожиданный ответ от сервера."
                
        except asyncio.TimeoutError:
            return f"⏱️ Таймаут выполнения команды."
        
    except Exception as e:
        print(f"[DEBUG] Single tool error: {e}")
        return f"❌ Ошибка выполнения команды: {str(e)}"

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
