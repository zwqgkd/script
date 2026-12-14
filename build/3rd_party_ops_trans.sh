#!/usr/bin/env bash
set -euo pipefail

# Run on the host. Configure network access before invoking this script.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
WORKSPACE="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"
ROOT="$WORKSPACE/ops-transformer"
DEPS="$ROOT/third_party"
WHEEL_DIR="$DEPS/wheels"
LOG_DIR="$WORKSPACE/output/log"
LOG_FILE="$LOG_DIR/3rd_party.log"
VENV="$WORKSPACE/.venv_ops_trans"
CONTAINER_NAME="${CONTAINER_NAME:-sglang-kda-opt}"
CONTAINER_WORKSPACE="${CONTAINER_WORKSPACE:-/workspace}"

if [[ -z "${PYTHON_BIN:-}" ]]; then
    if [[ -x "$WORKSPACE/.python3.12.15/bin/python3.12" ]]; then
        PYTHON_BIN="$WORKSPACE/.python3.12.15/bin/python3.12"
    elif command -v python3.12 >/dev/null 2>&1; then
        PYTHON_BIN=python3.12
    elif [[ -x "$HOME/miniconda3/bin/python3.12" ]]; then
        PYTHON_BIN="$HOME/miniconda3/bin/python3.12"
    else
        PYTHON_BIN=python3
    fi
fi

PYTHON_ONLY=0
case "${1:-}" in
    --python-only) PYTHON_ONLY=1 ;;
    '') ;;
    *) echo "Usage: bash $0 [--python-only]" >&2; exit 2 ;;
esac
if (( ! PYTHON_ONLY )) && [[ ! -f "$ROOT/scripts/download_3rd_party.sh" ]]; then
    printf 'Dependency downloader not found: %s\n' "$ROOT/scripts/download_3rd_party.sh" >&2
    echo 'Use --python-only to prepare only the virtual environment on branches without this downloader.' >&2
    exit 1
fi
command -v "$PYTHON_BIN" >/dev/null 2>&1 || {
    printf 'Python not found: %s\n' "$PYTHON_BIN" >&2
    exit 1
}

mkdir -p "$WHEEL_DIR" "$LOG_DIR"
cd -- "$ROOT"
{
    printf 'Workspace: %s\nPython: %s\nLog: %s\n' "$WORKSPACE" "$PYTHON_BIN" "$LOG_FILE"
    "$PYTHON_BIN" --version
    "$PYTHON_BIN" -c 'import sys; assert sys.version_info[:2] == (3, 12), "Host Python 3.12 is required"'
    host_arch="$(uname -m)"
    container_arch="$(docker exec "$CONTAINER_NAME" uname -m)"
    [[ "$host_arch" == "$container_arch" ]] || {
        printf 'Host architecture %s differs from container architecture %s; host-downloaded wheels would be incompatible.\n' "$host_arch" "$container_arch" >&2
        exit 1
    }
    printf 'Architecture: %s\n' "$host_arch"

    printf '\n[1/4] Downloading and verifying repository dependencies...\n'
    if (( ! PYTHON_ONLY )); then
        bash scripts/download_3rd_party.sh --cann_3rd_lib_path="$DEPS"
    else
        echo 'Python-only mode: skipping third-party source downloads.'
    fi

    printf '\n[2/4] Preparing gawk and the container Python virtual environment...\n'
    if ! docker exec "$CONTAINER_NAME" gawk --version >/dev/null 2>&1; then
        docker exec "$CONTAINER_NAME" sh -ec '
            . /etc/os-release
            test "$ID" = ubuntu && test "$VERSION_ID" = 22.04
        ' || { echo 'The offline gawk packages target Ubuntu 22.04.' >&2; exit 1; }
        deb_arch="$(docker exec "$CONTAINER_NAME" dpkg --print-architecture)"
        case "$deb_arch" in
            amd64) ubuntu=https://archive.ubuntu.com/ubuntu ;;
            arm64) ubuntu=https://ports.ubuntu.com/ubuntu-ports ;;
            *) echo "Unsupported gawk package architecture: $deb_arch" >&2; exit 1 ;;
        esac
        gawk_deb="gawk_5.1.0-1ubuntu0.2_$deb_arch.deb"
        sigsegv_deb="libsigsegv2_2.13-1ubuntu3_$deb_arch.deb"
        mkdir -p "$DEPS/debs"
        for pkg in "g/gawk/$gawk_deb" "libs/libsigsegv/$sigsegv_deb"; do
            dest="$DEPS/debs/${pkg##*/}"
            curl --fail --location --retry 3 --connect-timeout 30 --max-time 120 \
                --output "$dest.part" "$ubuntu/pool/main/$pkg"
            mv -- "$dest.part" "$dest"
        done
        container_debs="$CONTAINER_WORKSPACE/ops-transformer/third_party/debs"
        # gawk Pre-Depends on a configured libsigsegv2, so install them separately.
        docker exec --user 0 "$CONTAINER_NAME" dpkg -i "$container_debs/$sigsegv_deb"
        docker exec --user 0 "$CONTAINER_NAME" dpkg -i "$container_debs/$gawk_deb"
        docker exec "$CONTAINER_NAME" gawk --version >/dev/null
    fi
    # The host's interpreter and absolute paths are not portable into the container.
    # Create the interpreter environment there; install packages into its shared
    # site-packages directory from the host below.
    docker exec "$CONTAINER_NAME" env -u PYTHONPATH bash -c '
        set -e
        venv_dir="$1/.venv_ops_trans"
        if [[ ! -f "$venv_dir/pyvenv.cfg" ]]; then
            python3 -m venv --system-site-packages "$venv_dir"
        fi
        "$venv_dir/bin/python3" -c "import sys; assert sys.version_info[:2] == (3, 12); print(sys.executable)"
    ' bash "$CONTAINER_WORKSPACE"
    [[ -f "$VENV/pyvenv.cfg" ]] || { echo "The container workspace must mount $WORKSPACE" >&2; exit 1; }

    printf '\n[3/4] Downloading Python requirements...\n'
    torch_requirements="$WHEEL_DIR/torch_extension_requirements.txt"
    # The packages in this file are on PyPI; avoid querying the PyTorch extra index.
    sed '/^[[:space:]]*--extra-index-url[[:space:]]/d' \
        torch_extension/requirements.txt > "$torch_requirements"
    for attempt in 1 2 3; do
        if "$PYTHON_BIN" -m pip --disable-pip-version-check download \
            --only-binary=:all: --timeout 30 --retries 3 \
            --python-version 3.12 \
            --dest "$WHEEL_DIR" \
            --find-links="$WHEEL_DIR" \
            -r requirements.txt -r "$torch_requirements" \
            'scipy==1.14.1' 'ml-dtypes<0.6.0' build ninja packaging setuptools wheel; then
            break
        fi
        if (( attempt == 3 )); then
            echo 'Failed to download Python requirements after 3 attempts.' >&2
            exit 1
        fi
        printf 'Dependency download failed (attempt %s/3); retrying...\n' "$attempt" >&2
        sleep 3
    done

    printf '\n[4/4] Installing dependencies into the shared .venv_ops_trans from the host...\n'
    "$PYTHON_BIN" -m pip install --no-index --find-links="$WHEEL_DIR" \
        --target "$VENV/lib/python3.12/site-packages" --upgrade --no-compile \
        -r requirements.txt -r "$torch_requirements" \
        'scipy==1.14.1' 'ml-dtypes<0.6.0' build ninja packaging setuptools wheel
    # cannbot-dsl is already provided by dsl-deps; do not install another copy.
    docker exec "$CONTAINER_NAME" env \
        PYTHONPATH="$CONTAINER_WORKSPACE/dsl-deps" \
        "$CONTAINER_WORKSPACE/.venv_ops_trans/bin/python3" -c '
from importlib.metadata import version
import cannbotdsl, numpy, scipy, build, packaging
assert version("cannbot-dsl") == "0.8.5"
print("CANNBot DSL:", cannbotdsl.__file__)
print("NumPy:", numpy.__version__, "SciPy:", scipy.__version__)
'

    printf '\nOffline dependencies ready: %s\nPython build wheels: %s\n' "$DEPS" "$WHEEL_DIR"
    printf 'In the container: source %s/.venv_ops_trans/bin/activate\n' "$CONTAINER_WORKSPACE"
} 2>&1 | tee "$LOG_FILE"
