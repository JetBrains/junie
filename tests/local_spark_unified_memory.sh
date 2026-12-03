#!/bin/sh
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INSTALLER="$SCRIPT_DIR/../local/install.sh"

# Extract the two helper functions so we can test them without running the full installer.
FUNCS=$(sed -n '/^is_spark_unified_gpu() {/,/^}$/p; /^resolve_linux_nvidia_memory() {/,/^}$/p' "$INSTALLER")
eval "$FUNCS"

TMP_MEMINFO=$(mktemp)
trap 'rm -f "$TMP_MEMINFO"' EXIT

PASS=0
assert_eq() {
  title="$1"
  actual="$2"
  expected="$3"
  if [ "$actual" != "$expected" ]; then
    echo "FAIL [$title]: expected '$expected', got '$actual'" >&2
    exit 1
  fi
  echo "PASS $title"
  PASS=$((PASS + 1))
}

# 1. DGX Spark GB10 (Linux, [N/A] VRAM, 121 GiB MemTotal)
printf 'MemTotal:       127926272 kB\n' > "$TMP_MEMINFO"
resolve_linux_nvidia_memory "NVIDIA GB10" "[N/A]" "12.1" "$TMP_MEMINFO"
assert_eq "DGX Spark GB10 [N/A] memory" "$GPU_UNIFIED_MEM:$GPU_VRAM_MB" "true:124928"

# 2. RTX Spark N1X under WSL/Linux with 8 GiB carveout + 30 GiB VM RAM
printf 'MemTotal:       31457280 kB\n' > "$TMP_MEMINFO"
resolve_linux_nvidia_memory "NVIDIA RTX Spark N1X (6144-core Blackwell RTX GPU)" "8192" "12.1" "$TMP_MEMINFO"
assert_eq "RTX Spark N1X numeric carveout + half OS RAM" "$GPU_UNIFIED_MEM:$GPU_VRAM_MB" "true:23552"

# 3. Discrete 8 GB RTX 4060 (cc 8.9) stays at 8192 MiB
printf 'MemTotal:       67108864 kB\n' > "$TMP_MEMINFO"
resolve_linux_nvidia_memory "NVIDIA GeForce RTX 4060" "8192" "8.9" "$TMP_MEMINFO"
assert_eq "Discrete RTX 4060 stays discrete" "$GPU_UNIFIED_MEM:$GPU_VRAM_MB" "false:8192"

# 4. Discrete Blackwell RTX 5060 (cc 12.0) stays discrete
resolve_linux_nvidia_memory "NVIDIA GeForce RTX 5060" "8192" "12.0" "$TMP_MEMINFO"
assert_eq "Discrete RTX 5060 (cc 12.0) stays discrete" "$GPU_UNIFIED_MEM:$GPU_VRAM_MB" "false:8192"

# 5. Discrete GPU reporting [N/A] does NOT fall back to system RAM
resolve_linux_nvidia_memory "NVIDIA GeForce RTX 4090" "[N/A]" "8.9" "$TMP_MEMINFO"
assert_eq "Discrete GPU with [N/A] gets 0 MiB" "$GPU_UNIFIED_MEM:$GPU_VRAM_MB" "false:0"

echo "PASS: $PASS Linux Spark unified-memory cases"
