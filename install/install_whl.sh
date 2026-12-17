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

pip_index_url="${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}"

evalscope_ready() {
    "$python_bin" -c '
from importlib.metadata import version
if version("evalscope") != "1.15.1":
    raise SystemExit(1)
from evalscope.perf.main import run_perf_benchmark'
}

case "$wheel_source" in
    offline) ;;
    online)
        if evalscope_ready 2>/dev/null; then
            echo "Skipping EvalScope 1.15.1 (perf available)"
        else
            echo "Installing EvalScope with performance benchmarking support"
            "$python_bin" -m pip install --no-cache-dir --index-url "$pip_index_url" \
                'evalscope[perf]==1.15.1'
            evalscope_ready
        fi
        ;;
    *) echo "Unsupported WHEEL_SOURCE: $wheel_source (expected online or offline)" >&2; exit 2 ;;
esac

install_wheel() {
    local name="$1" version="$2" target="$3" module="$4"
    local dist="${name//-/_}" source
    local info="$target/$dist-$version.dist-info"
    local options=() other
    # pip --target can leave metadata from older installs behind.
    local latest="$info"
    for other in "$target/$dist-"*.dist-info; do
        if [[ "$other" -nt "$latest" ]]; then
            latest="$other"
        fi
    done
    if [[ "$latest" == "$info" && -s "$info/METADATA" && -s "$target/$module" ]] &&
        grep -q "^Tag: cp312-.*$arch" "$info/WHEEL"; then
        echo "Skipping $name==$version (already installed in $target)"
        return
    fi

    if [[ "$wheel_source" == offline ]]; then
        source="$(resolve_wheel "$dist-$version-*.whl")"
        options=(--no-index)
    else
        source="$name==$version"
        options=(--no-cache-dir --index-url "$pip_index_url" --only-binary=:all:)
    fi
    echo "Installing $name into $target"
    "$python_bin" -m pip install "${options[@]}" --no-deps --upgrade --force-reinstall \
        --target "$target" "$source"
}

install_wheel cannbot-dsl 0.8.5 "$dsl_target" cannbotdsl/core/compiler/torch_npu_integration.py
install_wheel mooncake-transfer-engine-non-cuda "$mooncake_version" "$mooncake_target" mooncake/engine.so

if patch -f -R --dry-run -d "$dsl_target" -p1 < "$dsl_patch" >/dev/null; then
    echo "Skipping $dsl_patch (already applied)"
elif patch --batch --forward --dry-run -d "$dsl_target" -p1 < "$dsl_patch"; then
    patch --batch --forward -d "$dsl_target" -p1 < "$dsl_patch"
else
    echo "Patch does not apply cleanly to the installed cannbot-dsl wheel" >&2
    exit 1
fi

echo "Installation complete"
