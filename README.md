# Docker Compose Lab — воспроизводимое окружение для веб-приложения

Учебное веб-приложение для учёта посещений (счётчик визитов), упакованное в Docker и Docker Compose для запуска одной командой без ручной установки зависимостей и настройки СУБД.

## О приложении и изменениях для контейнеризации

За основу взято собственное веб-приложение с клиент-серверной архитектурой:

- **proxy (`nginx:alpine`)** — reverse proxy, единственная точка входа на хост (`localhost:8080`). Проксирует `/` на `frontend:80` и `/api/` на `backend:4567/`.
- **frontend (React + Vite)** — одностраничный интерфейс с кнопкой обращения к API.
- **backend (Ruby 3.3 + Sinatra + Puma + `pg`)** — HTTP API для создания и чтения записей в таблице `visits`.
- **db (`postgres:17-alpine`)** — СУБД PostgreSQL, изолированная во внутренней сети `private-net`.

### Что сделано для контейнеризации

1. **Конфигурация через переменные окружения:** параметры подключения к БД (`DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`) читаются из `ENV`; в качестве хоста СУБД используется имя сервиса `db`.
2. **Автоматическая инициализация схемы:** скрипт `db/init.sql` монтируется в `/docker-entrypoint-initdb.d/init.sql:ro` и создаёт таблицу `visits` при первом старте на пустом томе.
3. **Многостадийные `Dockerfile`:**
   - В `backend/Dockerfile` стадия `builder` устанавливает компилятор и заголовки (`build-base`, `postgresql-dev`) и собирает нативный gem `pg`; финальный образ получает только `libpq`, `/usr/local/bundle`, `Gemfile*` и `app.rb`.
   - В `frontend/Dockerfile` стадия `builder` (`node:22-alpine`) собирает статику (`npm run build`), а в финальный образ `nginx:alpine` копируется только `/src/dist`.
4. **Диагностика и готовность:** добавлен эндпоинт `GET /health`, настроены `healthcheck` для `db` (`pg_isready`) и `backend`, порядок запуска через `depends_on` с `condition: service_healthy`, а ошибки БД в `backend/app.rb` выводятся в `stderr` для `docker compose logs`.
5. **Сетевая изоляция и хранение данных:** созданы две сети (`public-net` и `private-net` с `internal: true`), порт БД не публикуется на хост, данные PostgreSQL хранятся в именованном томе `pgdata`.

## Переменные окружения и быстрый запуск

Перед первым запуском скопируйте шаблон переменных окружения:

```bash
cp .env.example .env
```

Содержимое `.env.example` (учебные значения):

```env
DB_NAME=appdb
DB_USER=postgres
DB_PASSWORD=postgres
```

Запуск всего стека одной командой из корня проекта:

```bash
docker compose up -d --build --wait
```

После запуска приложение доступно по адресу `http://localhost:8080`.

### Основные HTTP-эндпоинты

- `GET http://localhost:8080/` — веб-интерфейс (React).
- `GET http://localhost:8080/api/health` — проверка состояния бэкенда.
- `POST http://localhost:8080/api/visits` — создать запись о визите (`201 Created`).
- `GET http://localhost:8080/api/visits` — получить список записей и их количество.
- `GET http://localhost:8080/api/ping` — создать запись и вернуть общее число визитов с временем БД (используется фронтендом).

## Эксперименты

### 1. Запуск из чистой копии

**Команды:**

```bash
git clone https://github.com/Batonium8/compose-ruby-react-postgres /tmp/clean-check
cd /tmp/clean-check
cp .env.example .env
docker compose -p clean_project up -d --build --wait
curl -X POST http://localhost:8080/api/visits
curl http://localhost:8080/api/visits
```

**Фактический вывод:**

```bash
curl -X POST http://localhost:8080/api/visits
{"id":1,"created_at":"2026-12-14 19:05:48.984906"}%

curl http://localhost:8080/api/visits
{"count":1,"visits":[{"id":1,"created_at":"2026-12-14 19:05:48.984906"}]}%
```

**Объяснение:** Флаг `-p clean_project` создаёт отдельный проект и новый пустой том `clean_project_pgdata`. PostgreSQL при первом старте автоматически выполняет `db/init.sql`, после прохождения `healthcheck` поднимается `backend` и `proxy`, и HTTP API сразу принимает и возвращает записи.

---

### 2. Кэш сборки

**Команды:**

```bash
docker compose build
# Внести небольшую правку (например, комментарий) в backend/app.rb
docker compose build --progress=plain
```

**Фактический вывод:**

```text
#23 [backend builder 5/6] RUN bundle install
#23 CACHED
```

**Объяснение:** В `backend/Dockerfile` файлы `Gemfile*` копируются и устанавливаются (`RUN bundle install`) до `COPY . .`. При изменении только `backend/app.rb` слой с зависимостями не меняется и берётся из кэша (`CACHED`), а пересобираются только слои, зависящие от исходного кода.

---

### 3. Пересоздание окружения

**Команды:**

```bash
curl -X POST http://localhost:8080/api/visits
docker compose down
docker volume ls | grep pgdata
docker compose up -d --wait
curl http://localhost:8080/api/visits
```

**Фактический вывод:**

```text
docker volume ls | grep pgdata
local     clean_project_pgdata
local     compose_lab_pgdata

docker compose down

docker compose up -d --wait

curl http://localhost:8080/api/visits
{"count":2,"visits":[{"id":2,"created_at":"2026-12-14 19:13:29.39513"},{"id":1,"created_at":"2026-12-14 19:05:48.984906"}]}
```

**Объяснение:** Команда `docker compose down` останавливает и удаляет контейнеры и сети, но сохраняет именованные тома. Данные PostgreSQL лежат в томе `<имя_проекта>_pgdata` (примонтированном в `/var/lib/postgresql/data`), поэтому после повторного запуска ранее созданная запись по-прежнему доступна по HTTP.

---

### 4. Недоступность СУБД

**Команды:**

```bash
docker compose stop db
curl -i http://localhost:8080/api/visits
docker compose logs --tail=20 backend
docker compose start db
curl -i http://localhost:8080/api/visits
```

**Фактический вывод:**

```text
docker compose -p clean_project stop db

curl -i http://localhost:8080/api/visits
HTTP/1.1 503 Service Unavailable
Server: nginx
Date: Mon, 14 Dec 2026 19:25:37 GMT
Content-Type: application/json
Content-Length: 84
Connection: keep-alive
x-content-type-options: nosniff

backend-1  | DB error: could not translate host name "db" to address: Name does not resolve
backend-1  | 172.19.0.4 - - [14/Dec/2026:19:25:37 +0000] "GET /visits HTTP/1.1" 503 84 0.1609

docker compose -p clean_project start db

curl -i http://localhost:8080/api/visits
HTTP/1.1 200 OK
Server: nginx
Date: Mon, 14 Dec 2026 19:26:22 GMT
Content-Type: application/json
Content-Length: 123
Connection: keep-alive
x-content-type-options: nosniff

{"count":2,"visits":[{"id":2,"created_at":"2026-12-14 19:13:29.39513"},{"id":1,"created_at":"2026-12-14 19:05:48.984906"}]}
```

**Объяснение:** При остановке контейнера `db` запрос к `/api/visits` возвращает `503 Service Unavailable`, а в логах `backend` фиксируется ошибка подключения к `db:5432` (`DB error: ...`). После `docker compose start db` сервис восстанавливается автоматически без перезапуска `backend`, поскольку новое соединение с PostgreSQL открывается на каждый входящий запрос.
