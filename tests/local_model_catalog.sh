#!/bin/sh
# Exercise macOS hardware checks and feed resolution without downloading weights.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" JUNIE_HOME="$tmp/.junie" JUNIE_LOCAL_UPDATE_FILES_BASE_URL="file://$PWD/local"
unset JUNIE_LOCAL_MODEL_TEST_MODE
models="$HOME/.local/share/junie-local/models"

# Stop before installing the engine. Mock only the system information probes.
cat > "$tmp/install.sh" <<'MOCK'
uname() { case "$1" in -s) echo Darwin ;; -m) echo arm64 ;; esac; }
sw_vers() { echo 26.1; }
sysctl() { case "$2" in hw.memsize) echo "$((RAM * 1073741824))" ;; *) echo 'Apple M5' ;; esac; }
MOCK
grep -qx "# Main installation flow" local/install.sh
sed '/^# Main installation flow$/,$d' local/install.sh >> "$tmp/install.sh"
run() {
  sh "$tmp/install.sh" --json --channel "$channel" "$@" 2>"$tmp/log"
}
inkling=Inkling-2-Mini-UD-Q3_K_XL-Splash
qwen=Qwen4-35B-A3B-UD-Q3_K_XL-Splash
for channel in main eap; do
  export RAM=31
  if run --check-only; then exit 1; fi
  export RAM=32
  run --check-only
  run --model "$inkling"
  grep -Fq "$inkling" "$models/$inkling.json"
  if run --model "$qwen"; then exit 1; fi
  grep -q 'requires 40 GiB' "$tmp/log"
  export RAM=40
  run --model "$qwen"
  list=$(run --models)
  echo "$list" | grep -Fq "$qwen"
  echo "$list" | grep -Fq "$inkling"
  if echo "$list" | grep -q 'Qwen3'; then exit 1; fi
  for id in Qwen3.6-27B-MLX-4bit Qwen3.8-3.6-27B-blend-MLX-4bit; do
    if run --model "$id"; then exit 1; fi
    rm -f "$models"/*.json
    echo '{}' > "$models/$id.json"
    run --models | grep -Fq "$id"
    run --update
    grep -Fq "$id" "$models/$id.json"
    rm "$models/$id.json"
    after=$(run --models)
    [ "$after" = "$list" ]
  done
done
echo 'PASS: macOS memory limits and retired model updates'
