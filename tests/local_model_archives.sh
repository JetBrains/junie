#!/bin/sh
# Exercise the Unix installer's archive handling offline with tiny local files.
set -eu

installer="$(dirname "$0")/../local/install.sh"
BASE_DIR=$(mktemp -d)
trap 'rm -rf "$BASE_DIR"' EXIT
MODELS_DIR="$BASE_DIR/models"
DOWNLOAD_DIR="$BASE_DIR/downloads"
mkdir -p "$MODELS_DIR" "$DOWNLOAD_DIR"
GRAY='' RESET='' JUNIE_GREEN=''

# Load the actual install functions without running hardware or network checks.
awk '
  /^model_completion_marker\(\)/ { copy = 1 }
  /^install_model_if_needed\(\)/ { last = 1 }
  copy { print }
  last && /^}/ { exit }
' "$installer" > "$BASE_DIR/functions.sh"
. "$BASE_DIR/functions.sh"
sed -n '/^MAIN_ARCHIVE_INDEX=/,/^emit_event /{ /^emit_event /!p; }' "$installer" > "$BASE_DIR/main_path.sh"
get_main_archive_index() { echo 0; }
get_archive_field() {
  case "$2" in
    name) echo "$name" ;;
    modelId) echo "$id" ;;
    downloadUrl) echo "$url" ;;
    *) echo fixture ;;
  esac
}
emit_activity() { :; }
extract_with_progress() { unzip -qo "$1" -d "$2"; }
download_and_verify() { downloads=$((downloads + 1)); }

check_install() {
  downloads=0
  install_model_if_needed 0
  cmp "$BASE_DIR/payload" "$1"
  . "$BASE_DIR/main_path.sh"
  [ "$MAIN_MODEL_PATH" = "$2" ]
  install_model_if_needed 0
  [ "$downloads" -eq 1 ]
  rm -rf "$2"
  install_model_if_needed 0
  [ "$downloads" -eq 2 ]
  cmp "$BASE_DIR/payload" "$1"
}

echo 'model data' > "$BASE_DIR/payload"
for ext in pack strata gguf; do
  id="model-$ext"
  name="$id.$ext"
  url="https://example.org/$name?source=other.zip"
  cp "$BASE_DIR/payload" "$DOWNLOAD_DIR/$name"
  check_install "$MODELS_DIR/$name" "$MODELS_DIR/$name"
done

# Qwen4 and Splash use extensionless names with .zip download URLs.
for name in bundle bundle.ZIP; do
  id=bundle
  url='https://example.org/bundle.zip?version=1'
  if [ "$name" = bundle.ZIP ]; then url='https://example.org/download'; fi
  mkdir -p "$BASE_DIR/$id"
  cp "$BASE_DIR/payload" "$BASE_DIR/$id/weights"
  (cd "$BASE_DIR" && zip -q fixture.zip "$id/weights")
  mv "$BASE_DIR/fixture.zip" "$DOWNLOAD_DIR/$name"
  rm -rf "$MODELS_DIR/$id"
  check_install "$MODELS_DIR/$id/weights" "$MODELS_DIR/$id"
done
echo 'PASS: local model archive handling'
