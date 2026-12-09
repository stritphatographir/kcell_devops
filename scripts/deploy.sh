#!/usr/bin/env bash
set -euo pipefail

STATE_DIR="${STATE_DIR:-$HOME/monitoring-stack}"
ENV_FILE="$STATE_DIR/.env"
LOCK_FILE="$STATE_DIR/.env.lock"

usage() {
  cat >&2 <<'EOF'
Usage:
  scripts/deploy.sh deploy <nginx|prometheus|grafana> <new_tag>
  scripts/deploy.sh smoke  <nginx|prometheus|grafana> <new_tag> [prev_tag]
EOF
  exit 2
}

tag_var_for() {
  case "$1" in
    nginx) echo "NGINX_TAG" ;;
    prometheus) echo "PROMETHEUS_TAG" ;;
    grafana) echo "GRAFANA_TAG" ;;
    *) echo "Unknown service: $1" >&2; exit 2 ;;
  esac
}

read_env_key() {
  local key="$1"
  [ -f "$ENV_FILE" ] || return 0
  awk -v k="$key" '
    index($0, k "=") == 1 {
      print substr($0, length(k) + 2)
      exit
    }
  ' "$ENV_FILE"
}

write_env_key() {
  local key="$1" val="$2" tmp
  tmp="$(mktemp "$STATE_DIR/.env.tmp.XXXXXX")"
  chmod 600 "$tmp"
  KEY="$key" VAL="$val" awk '
    BEGIN { k = ENVIRON["KEY"]; v = ENVIRON["VAL"]; updated = 0 }
    index($0, k "=") == 1 {
      print k "=" v
      updated = 1
      next
    }
    { print }
    END {
      if (!updated) print k "=" v
    }
  ' "$ENV_FILE" > "$tmp"
  mv "$tmp" "$ENV_FILE"
}

delete_env_key() {
  local key="$1" tmp
  tmp="$(mktemp "$STATE_DIR/.env.tmp.XXXXXX")"
  chmod 600 "$tmp"
  awk -v k="$key" 'index($0, k "=") != 1 { print }' "$ENV_FILE" > "$tmp"
  mv "$tmp" "$ENV_FILE"
}

check_health() {
  local service="$1" expected_tag="$2" body
  case "$service" in
    nginx)
      curl -fsS http://127.0.0.1:8080/healthz >/dev/null \
        && body="$(curl -fsS http://127.0.0.1:8080/)" \
        && grep -q "build_sha=${expected_tag}" <<< "$body"
      ;;
    prometheus)
      curl -fsS http://127.0.0.1:9090/-/healthy >/dev/null
      ;;
    grafana)
      body="$(curl -fsS http://127.0.0.1:3000/api/health)" \
        && grep -q '"database": "ok"' <<< "$body"
      ;;
  esac
}

smoke_attempts_for() {
  case "$1" in
    grafana) echo 20 ;;
    *) echo 15 ;;
  esac
}

cmd_deploy() {
  local service="$1" new_tag="$2"
  local tag_var prev_tag
  tag_var="$(tag_var_for "$service")"

  mkdir -p "$STATE_DIR"
  touch "$ENV_FILE"
  chmod 600 "$ENV_FILE"

  exec 9>"$LOCK_FILE"
  flock 9

  prev_tag="$(read_env_key "$tag_var")"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    echo "prev_tag=${prev_tag}" >> "$GITHUB_OUTPUT"
  fi

  write_env_key "$tag_var" "$new_tag"
  if [ -n "${GF_PASSWORD:-}" ]; then
    write_env_key "GF_SECURITY_ADMIN_PASSWORD" "$GF_PASSWORD"
  fi

  flock -u 9

  docker compose --env-file "$ENV_FILE" up -d --no-deps "$service"
  docker compose --env-file "$ENV_FILE" ps
}

prune_old_images() {
  local service="$1" current_tag="$2" keep=3
  local old_tags
  old_tags="$(docker images "monitoring/${service}" --format '{{.Tag}}' \
    | grep -Ev "^(latest|<none>|${current_tag})$" \
    | tail -n +"$((keep + 1))" || true)"
  while IFS= read -r tag; do
    if [ -n "$tag" ]; then
      docker rmi "monitoring/${service}:${tag}" >/dev/null 2>&1 || true
    fi
  done <<< "$old_tags"
}

cmd_smoke() {
  local service="$1" new_tag="$2" prev_tag="${3:-}"
  local tag_var attempts
  tag_var="$(tag_var_for "$service")"
  attempts="$(smoke_attempts_for "$service")"

  for _ in $(seq 1 "$attempts"); do
    if check_health "$service" "$new_tag"; then
      echo "Smoke check passed: ${service} is healthy on tag ${new_tag}"
      prune_old_images "$service" "$new_tag"
      return 0
    fi
    sleep 2
  done

  echo "::error::Smoke check failed for monitoring/${service}:${new_tag}"
  exec 9>"$LOCK_FILE"
  flock 9
  if [ -n "$prev_tag" ] && [ "$prev_tag" != "$new_tag" ]; then
    echo "Rolling back ${service} to previous tag: ${prev_tag}"
    write_env_key "$tag_var" "$prev_tag"
    flock -u 9
    docker compose --env-file "$ENV_FILE" up -d --no-deps "$service"
  else
    echo "No previous tag recorded; clearing failed ${tag_var} entry from ${ENV_FILE}"
    delete_env_key "$tag_var"
    flock -u 9
  fi
  return 1
}

[ "$#" -ge 3 ] || usage
command="$1"
service="$2"
new_tag="$3"
prev_tag="${4:-}"

case "$command" in
  deploy) cmd_deploy "$service" "$new_tag" ;;
  smoke)  cmd_smoke "$service" "$new_tag" "$prev_tag" ;;
  *) usage ;;
esac
