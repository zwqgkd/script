#!/usr/bin/env bash
set -euo pipefail

# Run on the host after configuring network access, e.g. source set_proxy.sh.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
WORKSPACE="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"
ROOT="$WORKSPACE/ops-nn"
DEPS="$ROOT/third_party"
WHEEL_DIR="$DEPS/wheels"
LOG_DIR="$WORKSPACE/output/log"
LOG_FILE="$LOG_DIR/3rd_party_ops_nn.log"

if [[ -z "${PYTHON_BIN:-}" ]]; then
    if [[ -x "$WORKSPACE/.venv/bin/python3" ]]; then
        PYTHON_BIN="$WORKSPACE/.venv/bin/python3"
    else
        PYTHON_BIN=python3
    fi
fi
for tool in curl git sha256sum "$PYTHON_BIN"; do
    command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }
done
[[ -f "$ROOT/requirements.txt" ]] || { echo "Missing ops-nn repository: $ROOT" >&2; exit 1; }

read_cmake_value() {
    "$PYTHON_BIN" - "$1" "$2" <<'PY'
import re
import sys
from pathlib import Path

match = re.search(r"set\(\s*" + re.escape(sys.argv[2]) + r'\s+"?([^\s"\)]+)', Path(sys.argv[1]).read_text())
if not match:
    raise SystemExit(f"Missing {sys.argv[2]} in {sys.argv[1]}")
print(match[1])
PY
}

download() {
    local url="$1" hash="$2" relative="$3"
    local dest="$DEPS/$relative"
    mkdir -p "$(dirname "$dest")"
    if [[ -f "$dest" ]] && printf '%s  %s\n' "$hash" "$dest" | sha256sum --check --status; then
        printf '[REUSE] %s\n' "$relative"
        return
    fi
    printf '[DOWNLOAD] %s\n' "$relative"
    curl --fail --location --retry 3 --connect-timeout 30 --max-time 600 \
        --progress-bar --output "$dest.part" "$url"
    printf '%s  %s\n' "$hash" "$dest.part" | sha256sum --check
    mv "$dest.part" "$dest"
}

download_repo() {
    local name="$1" commit="$2" dir="$DEPS/$1"
    printf '[GIT] %s at %s\n' "$name" "$commit"
    if [[ ! -d "$dir" ]]; then
        git init "$dir"
        git -C "$dir" remote add origin "https://gitcode.com/cann/$name.git"
    fi
    git -C "$dir" rev-parse --git-dir >/dev/null
    if ! git -C "$dir" cat-file -e "$commit^{commit}" 2>/dev/null; then
        git -C "$dir" fetch --progress --depth 1 origin "$commit"
    fi
    git -C "$dir" checkout --detach "$commit"
    if ! git -C "$dir" submodule update --init --recursive --depth 1 --progress --no-fetch; then
        git -C "$dir" submodule update --init --recursive --depth 1 --progress
    fi
    [[ "$(git -C "$dir" rev-parse HEAD)" == "$commit" ]]
}

mkdir -p "$WHEEL_DIR" "$DEPS/patch" "$LOG_DIR"
{
    printf 'Repository: %s\nPython: %s\nLog: %s\n' "$ROOT" "$PYTHON_BIN" "$LOG_FILE"
    "$PYTHON_BIN" --version
    cmake_tag="$(read_cmake_value "$ROOT/cmake/third_party/fetch_cann_cmake.cmake" CANN_CMAKE_TAG)"
    [[ "$cmake_tag" == master-066 ]] || { echo "Unsupported cann-cmake version: $cmake_tag" >&2; exit 1; }

    # Archive names and hashes match cann-cmake master-066's build recipes.
    base=https://cann-3rd.obs.cn-north-4.myhuaweicloud.com
    download "$base/cmake/cmake-master-066.tar.gz" dc3b4b2af23dfac66cf39760efc475181fc2d57844312d846c1dab5818c9e509 cmake-master-066.tar.gz
    download "$base/json/json-3.12.0.tar.gz" 4b92eb0c06d10683f7447ce9406cb97cd4b453be18d7279320f7b2f025c10187 json-3.12.0.tar.gz
    download "$base/eigen/eigen-5.0.0.tar.gz" 93f7f0462988b934e632a9fba58af55192ffceae38e8f46233f4f62cb1e79370 eigen-5.0.0.tar.gz
    download "$base/protobuf/protobuf-25.1.tar.gz" 9bd87b8280ef720d3240514f884e56a712f2218f0d693b48050c836028940a42 protobuf-25.1.tar.gz
    download "$base/abseil-cpp/abseil-cpp-20230802.1.tar.gz" 987ce98f02eefbaf930d6e38ab16aa05737234d7afbab2d5c4ea7adbe50c28ed abseil-cpp-20230802.1.tar.gz
    download "$base/makeself/makeself-release-2.5.0.tar.gz" 705d0376db9109a8ef1d4f3876c9997ee6bed454a23619e1dbc03d25033e46ea makeself-release-2.5.0.tar.gz
    download "$base/makeself/fix/makeself-2.5.0.patch" 0ecac3fe200221353322626900d5257a59d98347f83653b98456e08475994486 patch/makeself-2.5.0.patch
    download https://gitcode.com/cann-src-third-party/abseil-cpp/releases/download/20230802.1-h0/backport-CVE-2025-0838.patch a4e4ef6fc4f4c1ed871a3472c5e650068aaadaad2adfef2c8ccb00918bb36d8c patch/backport-CVE-2025-0838.patch

    download_repo opbase "$(read_cmake_value "$ROOT/cmake/third_party/opbase.cmake" OPBASE_TAG_ID)"
    download_repo ops-tensor "$(read_cmake_value "$ROOT/cmake/third_party/ops-tensor.cmake" OPTENSOR_TAG_ID)"

    # Offline system tools for Ubuntu 22.04 containers of the host's architecture.
    case "$(uname -m)" in
        x86_64)
            deb_arch=amd64
            ubuntu=https://archive.ubuntu.com/ubuntu
            dos2unix_hash=821f4f4e51624ae94c650c5f83e3520732704c67b61cbdb64ec5883a6b250884
            pigz_hash=2e35953ebac91f247455ecd91cd97eef984708356eb33689a050dced0b7172be
            ;;
        aarch64)
            deb_arch=arm64
            ubuntu=https://ports.ubuntu.com/ubuntu-ports
            dos2unix_hash=87d52bc14a45d3718b52ff44e3736e0c50681876179ff70c019a1b0bc02de61e
            pigz_hash=abeb7a967e3560264b0735de3d92d1d7afda589e1076b407edc7d74056e3e1c7
            ;;
        *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
    esac
    download "$ubuntu/pool/universe/d/dos2unix/dos2unix_7.4.2-2_$deb_arch.deb" "$dos2unix_hash" "debs/dos2unix_7.4.2-2_$deb_arch.deb"
    download "$ubuntu/pool/universe/p/pigz/pigz_2.6-1_$deb_arch.deb" "$pigz_hash" "debs/pigz_2.6-1_$deb_arch.deb"

    echo '[PYTHON] Downloading build dependencies for Python 3.12...'
    # Keep SciPy compatible with this branch's numpy<2 constraint.
    "$PYTHON_BIN" -m pip --disable-pip-version-check download \
        --only-binary=:all: --python-version 3.12 --dest "$WHEEL_DIR" \
        -r "$ROOT/requirements.txt" 'scipy==1.14.1' build packaging
    printf '\nOffline dependencies ready: %s\nPython build wheels: %s\n' "$DEPS" "$WHEEL_DIR"
    echo 'The container must already provide CANN, GCC, CMake, make and patch; offline tool debs target Ubuntu 22.04.'
} 2>&1 | tee "$LOG_FILE"
