# Стек мониторинга Nginx (Docker Compose + Prometheus + Grafana + CI/CD)

Стек состоит из 4 контейнеров: `nginx`, `nginx-exporter`, `prometheus` и `grafana`. Для каждого из трёх сервисов настроен отдельный CI/CD-пайплайн в GitHub Actions с деплоем на self-hosted runner.

## Архитектура

```mermaid
flowchart LR
    User["Пользователь / Браузер"] -->|":8080"| Nginx["nginx (unprivileged)<br/>:8080 статика и /healthz<br/>:8081 /stub_status"]
    Exporter["nginx-prometheus-exporter<br/>:9113 (только внутри сети)"] -->|":8081/stub_status"| Nginx
    Prom["Prometheus<br/>127.0.0.1:9090<br/>хранение 7d + алерт NginxDown"] -->|":9113/metrics (15s)"| Exporter
    Grafana["Grafana<br/>127.0.0.1:3000<br/>авто-провижининг"] -->|":9090"| Prom
```

### Структура репозитория

```text
.
├── nginx/                  # Unprivileged-образ nginx, конфиг, статическая страница с SHA сборки
├── prometheus/             # Образ Prometheus, конфиг скрейпа, правила алертов и тесты promtool
├── grafana/                # Образ Grafana, авто-провижининг datasource и дашборда Nginx
├── .github/workflows/      # Отдельные CI/CD-пайплайны с фильтрацией по путям (paths)
├── scripts/deploy.sh       # Обновление .env под блокировкой flock, деплой одного сервиса, smoke и откат
├── docs/screenshots/       # Скриншоты проверки
├── docker-compose.yml      # Стек из 4 сервисов, сеть, именованные volume, лимиты ресурсов
├── .env.example            # Шаблон переменных окружения (.env добавлен в .gitignore)
└── Makefile                # Команды для локальных проверок и управления стеком
```

## Быстрый старт (с нуля)

```bash
git clone https://github.com/stritphatographir/kcell_devops.git && cd kcell_devops
cp .env.example .env && sed -i 's/change_me_strong_password/YourStrongPassword123/' .env
docker compose up -d --build
docker compose ps
```

Адреса после запуска:
- **Nginx:** `http://<host>:8080/` (проверка здоровья: `/healthz`)
- **Prometheus:** `http://127.0.0.1:9090/targets` и `http://127.0.0.1:9090/alerts`
- **Grafana:** `http://127.0.0.1:3000` (логин: `admin`, пароль из `.env`)

> На удалённой ВМ откройте порты Prometheus и Grafana через SSH-туннель:
> `ssh -L 9090:127.0.0.1:9090 -L 3000:127.0.0.1:3000 <user>@<host>`

## Настройка self-hosted runner (GitHub Actions)

1. Откройте **Settings → Secrets and variables → Actions → New repository secret** и добавьте секрет `GF_SECURITY_ADMIN_PASSWORD`.
2. Откройте **Settings → Actions → Runners → New self-hosted runner** (Linux x64) и скопируйте токен регистрации.
3. Выдайте пользователю доступ к Docker (`sudo usermod -aG docker $USER`) и выполните на хосте:

```bash
mkdir -p ~/actions-runner && cd ~/actions-runner
curl -o actions-runner-linux-x64.tar.gz -L https://github.com/actions/runner/releases/download/v2.338.2/actions-runner-linux-x64-2.338.2.tar.gz
tar xzf actions-runner-linux-x64.tar.gz
./config.sh --url https://github.com/stritphatographir/kcell_devops --token <REGISTRATION_TOKEN>
sudo ./svc.sh install && sudo ./svc.sh start
```

### Безопасность CI/CD и откат

- **Фильтрация по путям (`paths`):** изменения в `nginx/`, `prometheus/` или `grafana/` запускают пайплайн только этого сервиса.
- **Безопасность публичного репозитория:** шаг `check` (`nginx -t`, `promtool check/test`, проверка JSON/YAML, `hadolint`) выполняется на GitHub-hosted `ubuntu-latest` для PR и пушей. Шаги `build`, `deploy` и `smoke` выполняются на `self-hosted` только при `push` в ветку `main`.
- **Изолированный деплой и откат:** `scripts/deploy.sh` атомарно обновляет тег сервиса (`${GITHUB_SHA::8}`) в `$HOME/monitoring-stack/.env` под блокировкой `flock`. Команда `docker compose up -d --no-deps <service>` перезапускает только целевой контейнер. Если `smoke` падает, скрипт возвращает предыдущий тег и завершает джобу с ошибкой.

## Скриншоты проверки

1. **Prometheus Targets (`prometheus` и `nginx` в состоянии `UP`):**
   ![Prometheus Targets](docs/screenshots/01-prometheus-targets.png)

2. **Автоматически загруженный дашборд Grafana (с данными после запросов к Nginx):**
   ![Grafana Dashboard](docs/screenshots/02-grafana-dashboard.png)

3. **Алерт `NginxDown` в состоянии `Firing` (через 1-2 минуты после `docker compose stop nginx`):**
   ![NginxDown Alert Firing](docs/screenshots/03-prometheus-alert-firing.png)

4. **CI/CD-пайплайн (запуск одного сервиса: `check` → `build` → `deploy` → `smoke`):**
   ![CI/CD Pipeline](docs/screenshots/04-cicd-pipeline.png)

## Что оставил за рамками ТЗ и следующие шаги

При развитии проекта до продакшена я бы добавил:
1. **Alertmanager + Telegram/Slack:** сейчас алерт `NginxDown` срабатывает в Prometheus `/alerts` по требованиям ТЗ. В продакшене алерты нужно отправлять дежурным с группировкой и подавлением дублей.
2. **HTTPS / TLS-терминация:** поставить обратный прокси (Caddy, Traefik или certbot) перед `nginx` с автопродлением сертификатов.
3. **Реестр образов (GHCR) и Trivy:** публиковать образы с тегом коммита в `ghcr.io` вместо локальной сборки на хосте и сканировать их на уязвимости до деплоя.
4. **Бэкапы Prometheus и Grafana:** настроить регулярные снапшоты volume `prometheus_data` и `grafana_data` в S3 или MinIO.
