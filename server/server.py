import asyncio
import json
import os
import platform
import signal
import sys
import time
import uuid
from dataclasses import dataclass
from typing import Optional

import psutil
import websockets
import base64
from pathlib import Path

try:
    import mss  # type: ignore
except Exception:  # pragma: no cover - allow running without screenshot
    mss = None

try:
    import pyperclip  # type: ignore
except Exception:  # pragma: no cover
    pyperclip = None

CONFIG_PATH = os.path.join(os.path.dirname(__file__), 'config.json')


@dataclass
class Config:
    backend_url: str
    server_name: str
    server_code: str
    backend_ip: str = "5.83.140.100"
    backend_port: int = 8000


def load_config() -> Config:
    if not os.path.exists(CONFIG_PATH):
        raise RuntimeError(f"Missing {CONFIG_PATH}")
    with open(CONFIG_PATH, 'r', encoding='utf-8') as f:
        data = json.load(f)
    return Config(
        backend_url=data.get('backend_url', 'http://5.83.140.100:8000'),
        server_name=data.get('server_name', f"Server-{platform.node()}"),
        server_code=data.get('server_code', ''),
        backend_ip=data.get('backend_ip', '5.83.140.100'),
        backend_port=data.get('backend_port', 8000),
    )


def save_server_code(code: str):
    with open(CONFIG_PATH, 'r', encoding='utf-8') as f:
        data = json.load(f)
    data['server_code'] = code
    with open(CONFIG_PATH, 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def gen_code() -> str:
    # Stable, readable code
    # 4 letters + '-' + 4 digits
    letters = uuid.uuid4().hex[:4].upper()
    digits = str(int(time.time()))[-4:]
    return f"{letters}-{digits}"


def http_to_ws(url: str) -> str:
    if url.startswith('https://'):
        return 'wss://' + url[len('https://'):]
    if url.startswith('http://'):
        return 'ws://' + url[len('http://'):]
    # If no scheme, assume http and add ws://
    if not url.startswith(('ws://', 'wss://', 'http://', 'https://')):
        return 'ws://' + url
    return url


class Shell:
    def __init__(self):
        if os.name == 'nt':
            # Use PowerShell for a richer environment
            self.proc = asyncio.create_task(self._start_powershell())
        else:
            self.proc = asyncio.create_task(self._start_bash())
        self.process: Optional[asyncio.subprocess.Process] = None
        self._queue = asyncio.Queue()
        self._reader_task: Optional[asyncio.Task] = None

    async def _start_powershell(self):
        self.process = await asyncio.create_subprocess_exec(
            'powershell.exe', '-NoLogo', '-NoProfile',
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT,
            creationflags=0x08000000  # CREATE_NO_WINDOW
        )
        self._reader_task = asyncio.create_task(self._reader())

    async def _start_bash(self):
        self.process = await asyncio.create_subprocess_exec(
            '/bin/bash', '-i',
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT,
        )
        self._reader_task = asyncio.create_task(self._reader())

    async def ready(self):
        # Wait until process spawned
        while self.process is None:
            await asyncio.sleep(0.05)

    async def _reader(self):
        assert self.process and self.process.stdout
        while True:
            line = await self.process.stdout.readline()
            if not line:
                break
            await self._queue.put(line.decode(errors='ignore'))

    async def write(self, cmd: str):
        assert self.process and self.process.stdin
        to_send = cmd.rstrip('\n') + '\n'
        self.process.stdin.write(to_send.encode())
        await self.process.stdin.drain()

    async def read(self, timeout: float = 0.1) -> Optional[str]:
        try:
            return await asyncio.wait_for(self._queue.get(), timeout=timeout)
        except asyncio.TimeoutError:
            return None

    async def stop(self):
        if self.process and self.process.returncode is None:
            if os.name == 'nt':
                self.process.terminate()
            else:
                self.process.send_signal(signal.SIGTERM)
            try:
                await asyncio.wait_for(self.process.wait(), timeout=2)
            except asyncio.TimeoutError:
                self.process.kill()
        if self._reader_task:
            self._reader_task.cancel()


async def metrics_loop(ws, interval: float, server_id: str):
    while True:
        try:
            cpu = psutil.cpu_percent(interval=None)
            vm = psutil.virtual_memory()
            disk = psutil.disk_usage('C:\\' if os.name == 'nt' else '/')
            payload = {
                'cpu': cpu,
                'mem_percent': vm.percent,
                'mem_used': vm.used,
                'mem_total': vm.total,
                'disk_percent': disk.percent,
                'time': time.time(),
            }
            await ws.send(json.dumps({'type': 'metrics', 'payload': payload}))
        except Exception:
            # Will be handled by caller
            raise
        await asyncio.sleep(interval)


async def term_loop(ws, shell: Shell):
    # Pump shell output to server
    while True:
        line = await shell.read(timeout=0.5)
        if line is not None:
            msg = {'type': 'term_out', 'payload': {'line': line}}
            try:
                await ws.send(json.dumps(msg))
            except Exception:
                raise


async def agent_main():
    cfg = load_config()
    if not cfg.server_code:
        code = gen_code()
        save_server_code(code)
        cfg = load_config()
    code = cfg.server_code
    print("============================")
    print("Server code (use this in app to add server):", code)
    print("============================")

    # Use IP and port from config for more reliable connection
    ws_uri = f"ws://{cfg.backend_ip}:{cfg.backend_port}/agent/ws/{code.strip().upper()}"
    uri = ws_uri

    backoff = 1.0
    while True:
        try:
            async with websockets.connect(uri, ping_interval=20, ping_timeout=20, max_size=2**22) as ws:
                # hello with name
                hello = {'type': 'hello', 'payload': {'name': cfg.server_name}}
                await ws.send(json.dumps(hello))

                shell = Shell()
                await shell.ready()

                # Launch loops
                metrics_task = asyncio.create_task(metrics_loop(ws, 2.0, code))
                term_task = asyncio.create_task(term_loop(ws, shell))

                try:
                    while True:
                        msg = await ws.recv()
                        print(f"[AGENT DEBUG] Received message: {msg}")
                        try:
                            data = json.loads(msg)
                        except Exception as e:
                            print(f"[AGENT DEBUG] Failed to parse JSON: {e}")
                            continue
                        mtype = data.get('type')
                        payload = data.get('payload', {}) or {}
                        req_id = data.get('req_id')
                        print(f"[AGENT DEBUG] Processing message type: {mtype}")

                        async def send(obj_type: str, payload_obj: dict):
                            out = {"type": obj_type, "payload": payload_obj}
                            if req_id is not None:
                                out["req_id"] = req_id
                            print(f"[AGENT DEBUG] Sending response: {obj_type}")
                            await ws.send(json.dumps(out))

                        if mtype == 'term_in':
                            cmd = payload.get('cmd')
                            print(f"[AGENT DEBUG] Terminal command: {cmd}")
                            if isinstance(cmd, str):
                                await shell.write(cmd)
                        elif mtype == 'sys_info':
                            print(f"[AGENT DEBUG] Processing sys_info request")
                            try:
                                info = {
                                    'platform': platform.platform(),
                                    'system': platform.system(),
                                    'release': platform.release(),
                                    'machine': platform.machine(),
                                    'python': sys.version,
                                    'cpu_count': psutil.cpu_count(logical=True),
                                    'boot_time': psutil.boot_time(),
                                    'hostname': platform.node(),
                                }
                                print(f"[AGENT DEBUG] Sending sys_info response: {info}")
                                await send('sys_info', info)
                            except Exception as e:
                                print(f"[AGENT DEBUG] sys_info failed: {e}")
                                await send('error', {'message': f'sys_info failed: {e}'})
                        elif mtype == 'ps_list':
                            print(f"[AGENT DEBUG] Processing ps_list request")
                            try:
                                procs = []
                                for p in psutil.process_iter(['pid', 'name', 'username', 'cpu_percent', 'memory_info']):
                                    info = p.info
                                    procs.append({
                                        'pid': int(info.get('pid', 0)),
                                        'name': info.get('name') or '',
                                        'user': info.get('username') or '',
                                        'cpu': float(info.get('cpu_percent') or 0.0),
                                        'rss': int(getattr(info.get('memory_info'), 'rss', 0) or 0),
                                    })
                                print(f"[AGENT DEBUG] Sending ps_list response with {len(procs)} processes")
                                await send('ps_list', {'items': procs})
                            except Exception as e:
                                print(f"[AGENT DEBUG] ps_list failed: {e}")
                                await send('error', {'message': f'ps_list failed: {e}'})
                        elif mtype == 'ps_kill':
                            pid = payload.get('pid')
                            try:
                                if isinstance(pid, int):
                                    psutil.Process(pid).kill()
                                    await send('ps_kill', {'ok': True, 'pid': pid})
                                else:
                                    await send('ps_kill', {'ok': False, 'error': 'pid must be int'})
                            except Exception as e:
                                await send('ps_kill', {'ok': False, 'error': str(e), 'pid': pid})
                        elif mtype == 'file_list':
                            print(f"[AGENT DEBUG] Processing file_list request")
                            try:
                                requested_path = payload.get('path', '')
                                entries = []
                                
                                # Handle special paths
                                if requested_path == '' or requested_path == '__drives__':
                                    # Show system drives/volumes
                                    if os.name == 'nt':  # Windows
                                        import string
                                        for drive_letter in string.ascii_uppercase:
                                            drive_path = f"{drive_letter}:\\"
                                            if os.path.exists(drive_path):
                                                try:
                                                    # Get drive info
                                                    usage = psutil.disk_usage(drive_path)
                                                    total_gb = usage.total / (1024**3)
                                                    free_gb = usage.free / (1024**3)
                                                    entries.append({
                                                        'name': f"Диск {drive_letter}: ({free_gb:.1f} ГБ свободно из {total_gb:.1f} ГБ)",
                                                        'is_dir': True,
                                                        'size': 0,
                                                        'path': drive_path,
                                                    })
                                                except Exception:
                                                    entries.append({
                                                        'name': f"Диск {drive_letter}:",
                                                        'is_dir': True,
                                                        'size': 0,
                                                        'path': drive_path,
                                                    })
                                    else:  # Unix-like systems
                                        # Show root and common directories
                                        common_paths = [
                                            ('/', 'Корневая файловая система'),
                                            ('/home', 'Домашние папки'),
                                            ('/usr', 'Системные программы'),
                                            ('/var', 'Переменные данные'),
                                            ('/tmp', 'Временные файлы'),
                                        ]
                                        for path_str, description in common_paths:
                                            if os.path.exists(path_str):
                                                entries.append({
                                                    'name': description,
                                                    'is_dir': True,
                                                    'size': 0,
                                                    'path': path_str,
                                                })
                                    
                                    print(f"[AGENT DEBUG] Sending drives list with {len(entries)} drives")
                                    await send('file_list', {'path': '', 'entries': entries})
                                
                                elif requested_path == '~':
                                    # Home directory
                                    home_path = Path.home()
                                    for child in home_path.iterdir():
                                        try:
                                            entries.append({
                                                'name': child.name,
                                                'is_dir': child.is_dir(),
                                                'size': child.stat().st_size if child.is_file() else 0,
                                                'path': str(child),
                                            })
                                        except Exception:
                                            continue
                                    print(f"[AGENT DEBUG] Sending home directory with {len(entries)} entries")
                                    await send('file_list', {'path': str(home_path), 'entries': entries})
                                
                                else:
                                    # Regular directory listing
                                    path = Path(requested_path)
                                    if not path.exists():
                                        await send('file_list', {'path': str(path), 'entries': [], 'error': 'Путь не существует'})
                                        return
                                        
                                    for child in path.iterdir():
                                        try:
                                            entries.append({
                                                'name': child.name,
                                                'is_dir': child.is_dir(),
                                                'size': child.stat().st_size if child.is_file() else 0,
                                                'path': str(child),
                                            })
                                        except Exception:
                                            continue
                                    
                                    print(f"[AGENT DEBUG] Sending file_list response with {len(entries)} entries")
                                    await send('file_list', {'path': str(path), 'entries': entries})
                                    
                            except Exception as e:
                                print(f"[AGENT DEBUG] file_list failed: {e}")
                                await send('error', {'message': f'file_list failed: {e}'})
                        elif mtype == 'file_read':
                            try:
                                path = Path(str(payload.get('path')))
                                max_bytes = int(payload.get('max_bytes') or 200000)
                                data_bytes = path.read_bytes()
                                if len(data_bytes) > max_bytes:
                                    await send('file_read', {'ok': False, 'error': f'file too large: {len(data_bytes)} bytes'})
                                else:
                                    b64 = base64.b64encode(data_bytes).decode()
                                    await send('file_read', {'ok': True, 'path': str(path), 'b64': b64})
                            except Exception as e:
                                await send('file_read', {'ok': False, 'error': str(e)})
                        elif mtype == 'file_write':
                            try:
                                path = Path(str(payload.get('path')))
                                b64 = payload.get('b64')
                                if not isinstance(b64, str):
                                    await send('file_write', {'ok': False, 'error': 'b64 required'})
                                else:
                                    data_bytes = base64.b64decode(b64)
                                    path.parent.mkdir(parents=True, exist_ok=True)
                                    path.write_bytes(data_bytes)
                                    await send('file_write', {'ok': True, 'path': str(path), 'size': len(data_bytes)})
                            except Exception as e:
                                await send('file_write', {'ok': False, 'error': str(e)})
                        elif mtype == 'screenshot':
                            print(f"[AGENT DEBUG] Processing screenshot request")
                            try:
                                if mss is None:
                                    print(f"[AGENT DEBUG] mss not installed")
                                    await send('screenshot', {'ok': False, 'error': 'mss not installed'})
                                else:
                                    with mss.mss() as sct:  # type: ignore
                                        img = sct.grab(sct.monitors[1])
                                        # Convert to PNG
                                        import io
                                        from PIL import Image  # pillow may not be installed; fallback to raw
                                        img_pil = Image.frombytes('RGB', img.size, img.rgb)
                                        buf = io.BytesIO()
                                        img_pil.save(buf, format='PNG')
                                        b64 = base64.b64encode(buf.getvalue()).decode()
                                        print(f"[AGENT DEBUG] Screenshot captured successfully")
                                        await send('screenshot', {'ok': True, 'b64': b64})
                            except Exception as e:
                                print(f"[AGENT DEBUG] screenshot failed: {e}")
                                await send('screenshot', {'ok': False, 'error': str(e)})
                        elif mtype == 'clipboard_get':
                            try:
                                if pyperclip is None:
                                    await send('clipboard_get', {'ok': False, 'error': 'pyperclip not installed'})
                                else:
                                    text = pyperclip.paste()
                                    await send('clipboard_get', {'ok': True, 'text': text})
                            except Exception as e:
                                await send('clipboard_get', {'ok': False, 'error': str(e)})
                        elif mtype == 'clipboard_set':
                            try:
                                if pyperclip is None:
                                    await send('clipboard_set', {'ok': False, 'error': 'pyperclip not installed'})
                                else:
                                    text = str(payload.get('text') or '')
                                    pyperclip.copy(text)
                                    await send('clipboard_set', {'ok': True})
                            except Exception as e:
                                await send('clipboard_set', {'ok': False, 'error': str(e)})
                finally:
                    metrics_task.cancel()
                    term_task.cancel()
                    await shell.stop()
            backoff = 1.0
        except (OSError, websockets.exceptions.WebSocketException) as e:
            print(f"[agent] connection error: {e}. Reconnecting in {backoff:.1f}s...")
            await asyncio.sleep(backoff)
            backoff = min(backoff * 2, 15)
        except KeyboardInterrupt:
            print("[agent] Stopped by user")
            break
        except Exception as e:
            print(f"[agent] Unexpected error: {e}")
            await asyncio.sleep(backoff)
            backoff = min(backoff * 2, 15)


if __name__ == '__main__':
    try:
        asyncio.run(agent_main())
    except KeyboardInterrupt:
        pass
