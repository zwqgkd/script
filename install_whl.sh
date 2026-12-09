#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
root_dir="$(dirname -- "$script_dir")"
wheel_dir="$root_dir/whl"
dsl_target="${DSL_TARGET:-$root_dir/dsl-deps-085}"
mooncake_target="${MOONCAKE_TARGET:-$root_dir/mooncake-deps-0311}"
dsl_patch="${DSL_PATCH:-$root_dir/cannbot-dsl-kda.patch}"
python_bin="${PYTHON_BIN:-python3}"

"$python_bin" - <<'PY'
import platform
import sys

if sys.version_info[:2] != (3, 12) or platform.system() != "Linux" or platform.machine() != "x86_64":
    raise SystemExit("This script requires Linux x86_64 and Python 3.12")
PY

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

sgl_wheel="$(resolve_wheel 'sgl_kernel_npu-*.whl')"
dsl_wheel="$(resolve_wheel 'cannbot_dsl-0.8.5-*.whl')"
mooncake_wheel="$(resolve_wheel 'mooncake_transfer_engine_non_cuda-0.3.11-*.whl')"

echo "Replacing sgl-kernel-npu in the current Python environment"
"$python_bin" -m pip install --no-index --no-deps --force-reinstall "$sgl_wheel"

echo "Installing cannbot-dsl into $dsl_target"
"$python_bin" -m pip install --no-index --no-deps --upgrade --force-reinstall \
    --target "$dsl_target" "$dsl_wheel"

echo "Installing mooncake into $mooncake_target"
"$python_bin" -m pip install --no-index --no-deps --upgrade --force-reinstall \
    --target "$mooncake_target" "$mooncake_wheel"

echo "Applying $dsl_patch to $dsl_target"
if patch --batch --forward --dry-run -d "$dsl_target" -p1 < "$dsl_patch"; then
    patch --batch --forward -d "$dsl_target" -p1 < "$dsl_patch"
else
    echo "Patch does not apply cleanly to the installed cannbot-dsl wheel" >&2
    exit 1
fi

echo "Installation complete"
