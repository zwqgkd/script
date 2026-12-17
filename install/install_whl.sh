#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(dirname -- "$script_dir")"
root_dir="$(dirname -- "$repo_dir")"
dsl_target="${DSL_TARGET:-$root_dir/dsl-deps}"
mooncake_target="${MOONCAKE_TARGET:-$root_dir/mooncake-deps}"
dsl_patch="${DSL_PATCH:-$repo_dir/patch/cannbot-dsl-kda.patch}"
python_bin="${PYTHON_BIN:-python3}"
wheel_source="${WHEEL_SOURCE:-online}"

arch="$("$python_bin" - <<'PY'
import platform
import sys

if sys.version_info[:2] != (3, 12) or platform.system() != "Linux":
    raise SystemExit("This script requires Linux and Python 3.12")
machine = platform.machine()
if machine not in ("x86_64", "aarch64"):
    raise SystemExit(f"Unsupported architecture: {machine}")
print(machine)
PY
)"

case "$arch" in
    x86_64)
        wheel_dir="$root_dir/whl_x86"
        mooncake_version="0.3.11"
        ;;
    aarch64)
        wheel_dir="$root_dir/whl_arm"
        mooncake_version="0.3.13"
        ;;
esac

[[ -f "$dsl_patch" ]] || { echo "Missing patch: $dsl_patch" >&2; exit 1; }

resolve_wheel() {
    local pattern="$1"
    local matches=()
    shopt -s nullglob
    matches=("$wheel_dir"/$pattern)
    shopt -u nullglob
    if (( ${#matches[@]} != 1 )); then
        echo "Expected exactly one wheel matching $wheel_dir/$pattern; found ${#matches[@]}" >&2
        exit 1
    fi
    printf '%s\n' "${matches[0]}"
}

case "$wheel_source" in
    offline)
        dsl_wheel="$(resolve_wheel 'cannbot_dsl-0.8.5-*.whl')"
        mooncake_wheel="$(resolve_wheel "mooncake_transfer_engine_non_cuda-$mooncake_version-*.whl")"
        echo "Installing cannbot-dsl into $dsl_target"
        "$python_bin" -m pip install --no-index --no-deps --upgrade --force-reinstall \
            --target "$dsl_target" "$dsl_wheel"
        echo "Installing mooncake into $mooncake_target"
        "$python_bin" -m pip install --no-index --no-deps --upgrade --force-reinstall \
            --target "$mooncake_target" "$mooncake_wheel"
        ;;
    online)
        pip_index_url="${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}"
        echo "Installing EvalScope with performance benchmarking support"
        "$python_bin" -m pip install --no-cache-dir --index-url "$pip_index_url" \
            'evalscope[perf]==1.15.1'
        "$python_bin" -c 'from evalscope.perf.main import run_perf_benchmark'
        echo "Installing cannbot-dsl into $dsl_target"
        "$python_bin" -m pip install --no-cache-dir --index-url "$pip_index_url" \
            --only-binary=:all: --no-deps --upgrade --force-reinstall \
            --target "$dsl_target" 'cannbot-dsl==0.8.5'
        echo "Installing mooncake into $mooncake_target"
        "$python_bin" -m pip install --no-cache-dir --index-url "$pip_index_url" \
            --only-binary=:all: --no-deps --upgrade --force-reinstall \
            --target "$mooncake_target" "mooncake-transfer-engine-non-cuda==$mooncake_version"
        ;;
    *) echo "Unsupported WHEEL_SOURCE: $wheel_source (expected online or offline)" >&2; exit 2 ;;
esac

echo "Applying $dsl_patch to $dsl_target"
if patch --batch --forward --dry-run -d "$dsl_target" -p1 < "$dsl_patch"; then
    patch --batch --forward -d "$dsl_target" -p1 < "$dsl_patch"
else
    echo "Patch does not apply cleanly to the installed cannbot-dsl wheel" >&2
    exit 1
fi

echo "Installation complete"
