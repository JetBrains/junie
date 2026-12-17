#!/bin/sh
# Exercise Unix engine PID detection and stop/restart handling offline.
set -eu

installer="$(dirname "$0")/../local/install.sh"
tmp=$(mktemp -d)
dummy_pid=""
cleanup() {
  if [ -n "$dummy_pid" ]; then
    kill "$dummy_pid" 2>/dev/null || true
    wait "$dummy_pid" 2>/dev/null || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT

# Extract the real functions from local/install.sh so tests track the script directly.
awk '
  /^get_json_field\(\)/ { copy = 1 }
  copy { print }
  copy && /^}/ { copy = 0 }
' "$installer" > "$tmp/functions.sh"
awk '
  /^get_engine_pids\(\)/ { copy = 1 }
  /^is_engine_healthy\(\)/ { last = 1 }
  copy { print }
  last && /^}/ { exit }
' "$installer" >> "$tmp/functions.sh"
awk '
  /^start_engine\(\)/ { copy = 1 }
  copy { print }
  copy && /^}/ { exit }
' "$installer" >> "$tmp/functions.sh"

# 1. Live pgrep check: packaged `python3 -I -m junie_local.packaged serve` argv is matched.
. "$tmp/functions.sh"
sh -c 'sleep 30; :' -- -m junie_local.packaged serve &
dummy_pid=$!
pids=$(get_engine_pids)
case "
$pids
" in
  *"
$dummy_pid
"*) ;;
  *)
    echo "FAIL: get_engine_pids did not match packaged serve process $dummy_pid (got: $pids)" >&2
    exit 1
    ;;
esac
kill "$dummy_pid" 2>/dev/null || true
wait "$dummy_pid" 2>/dev/null || true
dummy_pid=""

# 2. Stubbed pgrep checks: packaged serve, standalone binary, legacy binary, dedupe, and empty.
pgrep() {
  case "$1:$2" in
    '-f:[j]unie_local\.packaged serve') printf '4201\n4202\n' ;;
    -x:junie-local) printf '4202\n' ;;
    -x:junie-mlx-vlm) printf '4203\n' ;;
    *) return 1 ;;
  esac
}
pids=$(get_engine_pids)
expected=$(printf '4201\n4202\n4203')
[ "$pids" = "$expected" ] || { echo "FAIL: unexpected PIDs: $pids" >&2; exit 1; }
is_engine_running

pgrep() { return 1; }
pids=$(get_engine_pids)
[ -z "$pids" ] || { echo "FAIL: expected empty PIDs, got: $pids" >&2; exit 1; }
if is_engine_running; then
  echo "FAIL: is_engine_running should be false when no engine matches" >&2
  exit 1
fi

# Shared fixtures for start_engine() scenarios.
BASE_DIR="$tmp/base"
ENGINE_CTL="$tmp/serverctl.sh"
ENGINE_PORT=19239
GRAY='' RED='' YELLOW='' RESET=''
mkdir -p "$BASE_DIR"
printf '{"port": 19239, "api_key": "test-token"}\n' > "$BASE_DIR/server-config.json"
emit_error() { :; }
emit_warning() { printf 'warn:%s\n' "$1" >> "$tmp/events"; }
print_value() { :; }
sleep() { :; }

cat > "$ENGINE_CTL" <<EOF
#!/bin/sh
printf '%s\n' "\$1" >> "$tmp/ctl.log"
case "\$1" in
  stop)
    if [ ! -f "$tmp/ignore_stop" ]; then
      rm -f "$tmp/running_pid" "$tmp/healthy"
    fi
    ;;
  start)
    touch "$tmp/started"
    ;;
esac
EOF
chmod +x "$ENGINE_CTL"

pgrep() {
  if [ "$1" = "-f" ] && [ -f "$tmp/running_pid" ]; then
    cat "$tmp/running_pid"
    return 0
  fi
  return 1
}

curl() {
  url=""
  for arg in "$@"; do
    url="$arg"
  done
  case "$url" in
    */health)
      [ -f "$tmp/healthy" ] || return 22
      printf '{"status":"ok"}\n'
      ;;
    */status)
      [ -f "$tmp/started" ] || return 22
      printf '{"phase":"ready"}\n'
      ;;
    *) return 22 ;;
  esac
}

# 3. start_engine stops a running packaged engine before starting the new one.
: > "$tmp/ctl.log"
rm -f "$tmp/started" "$tmp/ignore_stop" "$tmp/healthy"
echo 7771 > "$tmp/running_pid"
start_engine >/dev/null
expected_ctl=$(printf 'stop\nstart')
[ "$(cat "$tmp/ctl.log")" = "$expected_ctl" ] || {
  echo "FAIL: expected stop then start, got: $(cat "$tmp/ctl.log")" >&2
  exit 1
}

# 4. start_engine falls back to kill -9 if serverctl stop leaves the packaged PID alive.
: > "$tmp/ctl.log"
: > "$tmp/kill.log"
rm -f "$tmp/started" "$tmp/healthy"
touch "$tmp/ignore_stop"
echo 7772 > "$tmp/running_pid"
kill() {
  printf '%s\n' "$*" >> "$tmp/kill.log"
  rm -f "$tmp/running_pid"
}
start_engine >/dev/null
[ "$(cat "$tmp/ctl.log")" = "$expected_ctl" ] || {
  echo "FAIL: expected stop then start on kill fallback, got: $(cat "$tmp/ctl.log")" >&2
  exit 1
}
[ "$(cat "$tmp/kill.log")" = "-9 7772" ] || {
  echo "FAIL: expected 'kill -9 7772', got: $(cat "$tmp/kill.log")" >&2
  exit 1
}
unset -f kill

# 5. start_engine still stops an engine answering /health even if pgrep finds no PIDs.
: > "$tmp/ctl.log"
rm -f "$tmp/started" "$tmp/ignore_stop" "$tmp/running_pid"
touch "$tmp/healthy"
start_engine >/dev/null
[ "$(cat "$tmp/ctl.log")" = "$expected_ctl" ] || {
  echo "FAIL: expected health fallback to stop then start, got: $(cat "$tmp/ctl.log")" >&2
  exit 1
}

echo 'PASS: local engine PID detection and stop/restart handling'
