#!/bin/bash
# Railway wrapper for the official heartexlabs/label-studio image. In order:
#   0. as root: hand the volume (root-owned on Railway) to the image's user 1001, then drop to it
#   1. too little memory, no volume or an unusable variable -> notice page, nothing started
#   2. sign in to Postgres; no answer or a wrong password -> notice page, retried every 15 s
#   3. database migrations, then the owner's account; both before anything answers requests.
#      A first install that was cut off is started again (see db.py)
#   4. upstream's production setup in one container: nginx on $PORT in front of uWSGI
# The notice page answers 200 on every path, so the deploy stays green and shows the reason.
set -u
R=/usr/local/share/railway
PY=/label-studio/.venv/bin/python
DATA=/label-studio/data
NOTICE=/tmp/railway-notice.txt
MIN_MB="${LABEL_STUDIO_MIN_MEMORY_MB:-450}"
export PORT="${PORT:-8080}"
cd /label-studio || exit 1

if [ "$(id -u)" = 0 ]; then
  mkdir -p "$DATA"
  if [ "$(stat -c %u "$DATA")" != 1001 ]; then chown -R 1001:0 "$DATA"; fi
  exec /usr/local/bin/python3 -c 'import os,sys; os.setgroups([]); os.setgid(0); os.setuid(1001); os.execv(sys.argv[1], sys.argv[1:])' "$0" "$@"
fi

log() { echo "[railway] $*"; }
notice_pid=""; nginx_pid=""; app_pid=""; job_pid=""; stopping=0

show_notice() { # title, body (paragraphs separated by blank lines)
  printf '%s\n%s\n' "$1" "$2" > "$NOTICE"
  if [ -z "$notice_pid" ] || ! kill -0 "$notice_pid" 2>/dev/null; then
    /usr/local/bin/python3 "$R/notice.py" "$NOTICE" &
    notice_pid=$!
  fi
}
stop_notice() {
  if [ -n "$notice_pid" ]; then
    kill "$notice_pid" 2>/dev/null; wait "$notice_pid" 2>/dev/null; notice_pid=""
  fi
}
stop_all() {
  stopping=1
  [ -n "$nginx_pid" ] && kill -QUIT "$nginx_pid" 2>/dev/null   # finish running requests
  [ -n "$app_pid" ] && kill -TERM "$app_pid" 2>/dev/null
  [ -n "$job_pid" ] && kill -TERM "$job_pid" 2>/dev/null
  stop_notice
  [ -n "$app_pid" ] && wait "$app_pid" 2>/dev/null
  [ -n "$nginx_pid" ] && wait "$nginx_pid" 2>/dev/null
  exit 0
}
trap stop_all TERM INT

nap() { sleep "$1" & wait $!; }
hold() { # title, body: show the notice until the next deploy
  log "$1"
  printf '%s\n' "$2" | sed '/^$/d; s/^/[railway]   /'
  show_notice "$1" "$2"
  while :; do nap 3600; done
}
job() { # run a command so that a stop signal reaches it; keep its exit code
  "$@" & job_pid=$!
  wait "$job_pid"; local rc=$?
  job_pid=""
  return $rc
}

# 1. Memory, volume, variables.
lim=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
[ "$lim" = max ] && lim=8589934592
mb=$((lim / 1024 / 1024))
if [ "$mb" -lt "$MIN_MB" ]; then
  hold "Label Studio needs more memory" "This service has ${mb} MB. Label Studio needs at least ${MIN_MB} MB: below that it is killed while it loads or imports data.

Give this service 0.5 GB or more in Railway (Settings, Resources) and redeploy. Postgres is a separate service and doesn't count here."
fi
if [ -n "${RAILWAY_ENVIRONMENT_ID:-}" ] && [ "${RAILWAY_VOLUME_MOUNT_PATH:-}" != "$DATA" ]; then
  hold "Label Studio needs its volume" "No volume is mounted at \`$DATA\`. Uploaded images, audio and documents are kept there, and without a volume they would be gone after the next deploy. Nothing has been started.

Attach a volume to this service with the mount path \`$DATA\` and redeploy."
fi
host="${LABEL_STUDIO_HOST:-}"; host="${host%/}"
if ! printf '%s' "$host" | grep -Eq '^https?://[A-Za-z0-9.-]+(:[0-9]+)?$'; then
  hold "Label Studio's address is wrong" "LABEL_STUDIO_HOST is \`${host}\`. It must be the full address people open, without a path, such as \`https://labels.example.com\`. Sign-in, invitation links and file links use it.

The template's default is \`https://\${{RAILWAY_PUBLIC_DOMAIN}}\`. Fix it and redeploy."
fi
export LABEL_STUDIO_HOST="$host"
SECRET_KEY="${SECRET_KEY:-}"
if [ "${#SECRET_KEY}" -lt 32 ]; then
  hold "Label Studio needs a secret key" "SECRET_KEY is empty or shorter than 32 characters. Sign-in cookies and API tokens are signed with it, so a guessable one lets a stranger in. Nothing has been started.

Set it to a long random value (the template generates one with \`\${{secret(64)}}\`) and redeploy. A new key signs everybody out and ends their API tokens."
fi
for v in LABEL_STUDIO_DISABLE_SIGNUP_WITHOUT_LINK LABEL_STUDIO_LOCAL_FILES_SERVING_ENABLED SSRF_PROTECTION_ENABLED ML_BLOCK_LOCAL_IP COLLECT_ANALYTICS; do
  val="${!v-}"
  if ! [[ "${val,,}" =~ ^(true|false|yes|no|on|off|1|0)$ ]]; then
    hold "A Label Studio setting is wrong" "$v is \`${val}\`. It must be \`true\` or \`false\`. Fix it and redeploy."
  fi
done
missing=""
for v in POSTGRE_HOST POSTGRE_USER POSTGRE_PASSWORD POSTGRE_NAME; do [ -n "${!v:-}" ] || missing="$missing $v"; done
if [ -n "$missing" ]; then
  hold "Label Studio is missing a database setting" "These variables are empty:$missing

With the bundled database they point at the Postgres service, for example \`\${{Postgres.RAILWAY_PRIVATE_DOMAIN}}\` for POSTGRE_HOST. Fix them and redeploy."
fi
export POSTGRE_PORT="${POSTGRE_PORT:-5432}"
if ! [[ "$POSTGRE_PORT" =~ ^[0-9]+$ ]]; then
  hold "Label Studio's database port is wrong" "POSTGRE_PORT is \`${POSTGRE_PORT}\`. It must be a number; Postgres uses \`5432\`. Fix it and redeploy."
fi

# 2 + 3. Database, migrations, owner account.
wait_for_db() {
  local waited=0 res rc detail
  while :; do
    res=$("$PY" "$R/db.py" check 2>&1); rc=$?
    [ $rc -eq 0 ] && return
    detail=$(printf '%s\n' "$res" | tail -n 1); detail="${detail#detail=}"
    case $rc in
      10) show_notice "Label Studio can't sign in to its database" "${detail}.

POSTGRE_USER and POSTGRE_PASSWORD on this service must match the ones Postgres was first started with. With the bundled database they are \`\${{Postgres.POSTGRES_USER}}\` and \`\${{Postgres.POSTGRES_PASSWORD}}\`; Postgres keeps its first password even if its variable changes later. Fix them and redeploy; this page retries every 15 seconds." ;;
      11) show_notice "Label Studio can't find its database" "Postgres answers, but ${detail}.

With the bundled database POSTGRE_NAME is \`\${{Postgres.POSTGRES_DB}}\`. Fix it and redeploy; this page retries every 15 seconds." ;;
      *) if [ $waited -ge 120 ]; then
           show_notice "Label Studio is waiting for its database" "Postgres at \`${POSTGRE_HOST}:${POSTGRE_PORT}\` hasn't answered for ${waited} seconds.

Check that the Postgres service is running and that POSTGRE_HOST is \`\${{Postgres.RAILWAY_PRIVATE_DOMAIN}}\`. Label Studio starts by itself as soon as the database answers."
         fi ;;
    esac
    log "database not ready: $detail"
    nap 15; waited=$((waited + 15))
  done
}

while :; do
  wait_for_db
  res=$("$PY" "$R/db.py" prepare 2>&1); rc=$?
  detail=$(printf '%s\n' "$res" | tail -n 1); detail="${detail#detail=}"
  if [ $rc -eq 20 ]; then
    hold "Label Studio can't create the owner account" "${detail}. Nobody can sign in yet, and nothing has been started.

Fix the variable on this service and redeploy."
  fi
  if [ $rc -eq 0 ]; then
    [ "$detail" = ok ] || log "$detail"
    log "checking the database (a first install takes a minute or two)"
    if job "$PY" /label-studio/label_studio/manage.py locked_migrate --no-input --verbosity 0 \
       && job "$PY" "$R/seed.py"; then
      break
    fi
    detail="the reason is in this service's Deploy Logs"
  fi
  [ "$stopping" = 1 ] && exit 0
  log "the database could not be prepared: $detail"
  show_notice "Label Studio could not prepare its database" "Setting up or updating the database failed: ${detail}.

It is tried again every minute. If this keeps happening after an update, go back to the previous deployment in Railway; nothing is served while the database is half-updated."
  nap 60
done
log "database ready"

# 4. nginx + uWSGI. Every process holds its own copy of the app (about 170 MB more each) and
# serves 4 requests at a time: one process below 1.8 GB, two above. UWSGI_PROCESSES overrides it.
if [ -z "${UWSGI_PROCESSES:-}" ]; then
  if [ "$mb" -lt 1800 ]; then UWSGI_PROCESSES=1; else UWSGI_PROCESSES=2; fi
fi
# Label Studio reads an upload into memory about three times over: the largest one follows the
# memory, so that two at once still fit (20 MB at 0.5 GB, 102 MB at 1 GB, 200 MB from 1.6 GB).
max_upload="${MAX_UPLOAD_MB:-$(( (mb - 340) / 6 ))}"
[[ "$max_upload" =~ ^[0-9]+$ ]] || max_upload=20
[ "$max_upload" -lt 20 ] && max_upload=20; [ "$max_upload" -gt 200 ] && max_upload=200
# A worker that kept a lot of memory after a big job is replaced once it is idle.
rss=$(( mb * 8 / 10 )); [ $rss -gt 1024 ] && rss=1024
export UWSGI_PROCESSES UWSGI_WORKER_RELOAD_ON_RSS="${UWSGI_WORKER_RELOAD_ON_RSS:-$rss}"
export UWSGI_WORKER_MAX_LIFETIME="${UWSGI_WORKER_MAX_LIFETIME:-86400}" UWSGI_WORKER_HARAKIRI="${UWSGI_WORKER_HARAKIRI:-600}"
export APP_WEBSERVER=uwsgi

exec 3>&1
/label-studio/deploy/docker-entrypoint.d/common/10-configure-nginx.sh 3>/dev/null
CONF="$OPT_DIR/nginx/nginx.conf"
sed -i -E "s~listen 8085;~listen [::]:${PORT} ipv6only=off;~; s~client_max_body_size 200m;~client_max_body_size ${max_upload}m;~" "$CONF"
log "starting: ${mb} MB, ${UWSGI_PROCESSES} process(es), uploads up to ${max_upload} MB"

while :; do
  stop_notice
  started=$(date +%s)
  /label-studio/.venv/bin/uwsgi --ini /label-studio/deploy/uwsgi.ini --threads 4 & app_pid=$!
  nginx -c "$CONF" -e stderr & nginx_pid=$!
  wait -n "$app_pid" "$nginx_pid"; rc=$?
  [ "$stopping" = 1 ] && exit 0
  if kill -0 "$app_pid" 2>/dev/null; then what=nginx; else what="Label Studio"; fi
  kill -TERM "$app_pid" "$nginx_pid" 2>/dev/null; wait "$app_pid" "$nginx_pid" 2>/dev/null
  app_pid=""; nginx_pid=""
  ran=$(( $(date +%s) - started ))
  log "$what stopped after ${ran}s (exit $rc)"
  show_notice "Label Studio stopped" "It stopped after ${ran} seconds; the reason is in this service's Deploy Logs. It is started again shortly.

If this keeps happening, check the logs and the memory limit of this service."
  if [ "$ran" -ge 120 ]; then nap 5; else nap 30; fi
  wait_for_db
done
