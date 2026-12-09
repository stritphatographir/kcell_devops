.PHONY: up down ps logs check check-compose check-nginx check-prometheus check-grafana load-test

NGINX_HOST_PORT ?= 8080

up:
	docker compose up -d --build

down:
	docker compose down

ps:
	docker compose ps

logs:
	docker compose logs -f --tail=50

check: check-compose check-nginx check-prometheus check-grafana

check-compose:
	docker compose --env-file .env.example config -q

check-nginx:
	docker run --rm -v "$(PWD)/nginx/nginx.conf:/etc/nginx/nginx.conf:ro" nginxinc/nginx-unprivileged:1.27-alpine nginx -t
	docker run --rm -i hadolint/hadolint:v2.12.0 < nginx/Dockerfile

check-prometheus:
	docker run --rm --entrypoint promtool -v "$(PWD)/prometheus:/etc/prometheus:ro" prom/prometheus:v3.2.1 check config /etc/prometheus/prometheus.yml
	docker run --rm --entrypoint promtool -v "$(PWD)/prometheus:/etc/prometheus:ro" prom/prometheus:v3.2.1 check rules /etc/prometheus/alerts.yml
	docker run --rm --entrypoint promtool -v "$(PWD)/prometheus:/etc/prometheus:ro" prom/prometheus:v3.2.1 test rules /etc/prometheus/alerts_test.yml
	docker run --rm -i hadolint/hadolint:v2.12.0 < prometheus/Dockerfile

check-grafana:
	python3 -c 'import glob, json, sys; files = glob.glob("grafana/dashboards/*.json"); assert files, "No dashboards found"; [sys.exit(f"{p}: expected >= 3 panels") for p in files if len(json.load(open(p, encoding="utf-8")).get("panels", [])) < 3]'
	docker run --rm -v "$(PWD)/grafana/provisioning:/provisioning:ro" mikefarah/yq:4 eval '.' /provisioning/datasources/prometheus.yml /provisioning/dashboards/dashboards.yml >/dev/null
	docker run --rm -i hadolint/hadolint:v2.12.0 < grafana/Dockerfile

load-test:
	@for i in $$(seq 1 30); do curl -s -o /dev/null "http://127.0.0.1:$(NGINX_HOST_PORT)/"; done
	@echo "Отправлено 30 запросов на http://127.0.0.1:$(NGINX_HOST_PORT)/"
