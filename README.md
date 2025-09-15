# Control App - Система мониторинга серверов

Приложение для удаленного мониторинга серверов с терминалом.

## Компоненты

1. **Backend** (FastAPI) - центральный сервер
2. **Server Agent** (Python) - агент на мониторимом сервере  
3. **Flutter App** - мобильное приложение

## Быстрый запуск

### 1. Backend
```bash
cd backend
python -m venv .venv
.venv\Scripts\pip install -r requirements.txt
.venv\Scripts\python backend.py
```

### 2. Server Agent
```bash
cd server
python -m venv .venv
.venv\Scripts\pip install -r requirements.txt
.venv\Scripts\python server.py
```
Скопируйте код сервера из консоли (например: ABCD-1234)

### 3. Flutter App
```bash
flutter pub get
flutter run
```

## Использование

1. Запустите backend и server agent
2. В приложении зарегистрируйтесь
3. Добавьте сервер по коду из консоли агента
4. Откройте сервер для мониторинга и терминала

## Конфигурация

- `backend/config.json` - настройки backend
- `server/config.json` - настройки агента
- `assets/app_config.json` - настройки приложения
