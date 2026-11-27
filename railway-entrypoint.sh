#!/bin/sh
# Maps Railway onto Nogon:
# - listens on $PORT (4433) on all interfaces, with the Railway domain as the base URL
#   (Nogon refuses requests whose origin doesn't match it);
# - everything lives on the volume at /data; a /data/config.yml, if you add one, is loaded;
# - Nogon is open to anyone when no login is configured, so a missing or empty access
#   token is replaced with a generated one, kept on the volume and printed in the logs;
# - a malformed variable is logged and replaced with a safe default, and a configuration
#   Nogon rejects gets a notice page instead of a crash loop.
set -u
log() { echo "[railway] $*"; }

DATA="${NOGON_DATA_DIR:-/data}"
export NOGON_DATA_DIR="$DATA"
mkdir -p "$DATA"
cd "$DATA" || exit 1

PORT="${PORT:-4433}"
case "$PORT" in '' | *[!0-9]*) log "PORT=$PORT is not a number, using 4433"; PORT=4433 ;; esac
export NOGON__SERVER__ADDRESS="[::]:$PORT"
unset NOGON_PORT HISTER_PORT

# Go otherwise sizes its heap from the host's RAM, not the container's limit.
limit=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
case "$limit" in '' | max | *[!0-9]*) limit= ;; esac
if [ -n "$limit" ] && [ -z "${GOMEMLIMIT:-}" ]; then
  export GOMEMLIMIT=$(( limit / 100 * 80 ))
fi

# --- the address Nogon is opened at -------------------------------------------------
valid_url() { echo "$1" | grep -Eq '^https?://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$'; }
url="${NOGON__SERVER__BASE_URL:-}"
url="${url%/}"
if ! valid_url "$url"; then
  [ -n "$url" ] && log "NOGON__SERVER__BASE_URL=$url is not a URL like https://search.example.com, using the Railway domain"
  if [ -n "${RAILWAY_PUBLIC_DOMAIN:-}" ]; then
    url="https://$RAILWAY_PUBLIC_DOMAIN"
  else
    url="http://localhost:$PORT"
    log "WARNING: this service has no public domain. Generate one under Settings > Networking, then redeploy."
  fi
fi
export NOGON__SERVER__BASE_URL="$url"

notice() {
  dir=/tmp/notice
  mkdir -p "$dir"
  echo '{"status":"notice"}' > "$dir/health"
  cat > "$dir/index.html" <<HTML
<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Nogon is not running</title>
<body style="font:16px/1.5 system-ui,sans-serif;max-width:40em;margin:4em auto;padding:0 1em">
<h1>Nogon is not running</h1>
<p>$1 Open this service's <b>Deploy Logs</b> on Railway: the lines above
"[railway] showing a notice page" say what to fix (a variable, or your own config.yml on the
volume). Fix it, then redeploy. Your index and settings on the volume are untouched.</p>
</body>
HTML
  log "showing a notice page until the problem is fixed"
  exec httpd -f -p "[::]:$PORT" -h "$dir"
}

# --- login --------------------------------------------------------------------------
# What Nogon would run with, after its own config file and variables are applied.
effective() { nogon config show 2>/dev/null | sed -n "s/^  $1: *//p" | head -n 1; }
if ! nogon config show > /dev/null 2>&1; then
  log "Nogon rejects this configuration:"
  nogon config validate 2>&1 | grep -i '^Error' | sed 's/^/[railway]   /'
  notice "Nogon rejects its configuration."
fi
token=$(effective access_token)
users=$(effective user_handling)
proxy=$(effective proxy_auth_header)
case "$token" in '' | '""' | "''") token= ;; esac
case "$proxy" in '' | '""' | "''") proxy= ;; esac
if [ -z "$token" ] && [ "$users" != true ] && [ -z "$proxy" ]; then
  f="$DATA/.railway-access-token"
  if [ ! -s "$f" ]; then
    ( umask 077; head -c 24 /dev/urandom | base64 | tr '+/' 'ab' | tr -d '=\n' > "$f" )
  fi
  NOGON__APP__ACCESS_TOKEN=$(cat "$f")
  export NOGON__APP__ACCESS_TOKEN
  log "NOGON__APP__ACCESS_TOKEN is empty, which would leave Nogon open to anyone with the address."
  log "Using a generated access token instead: $NOGON__APP__ACCESS_TOKEN"
  log "Set the variable to a token of your own to replace it."
fi

if ! nogon config validate > /dev/null 2>&1; then
  log "Nogon rejects this configuration:"
  nogon config validate 2>&1 | grep -i '^Error' | sed 's/^/[railway]   /'
  notice "Nogon rejects its configuration."
fi

log "Nogon starts at $url"
started=$(date +%s)
nogon listen &
pid=$!
stopping=
trap 'stopping=1; kill -TERM "$pid" 2>/dev/null' TERM INT
wait "$pid"; rc=$?
# wait returns early when the trap fires; wait again for the real exit status.
while kill -0 "$pid" 2>/dev/null; do wait "$pid"; rc=$?; done
[ -n "$stopping" ] && exit "$rc"
if [ $(( $(date +%s) - started )) -lt 60 ]; then
  notice "The server stopped right after starting (exit code $rc)."
fi
exit "$rc"
