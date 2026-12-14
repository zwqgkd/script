#!/usr/bin/env bash
set -euo pipefail

# Run on the host with network access.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd -- "$SCRIPT_DIR/../../ops-transformer" && pwd -P)"

if [[ -f "$ROOT/scripts/download_3rd_party.sh" ]]; then
  bash "$ROOT/scripts/download_3rd_party.sh"
else
  # MegaMoE needs this exact cache directory when the container is offline.
  tag="$(sed -n 's/^set(OPTENSOR_TAG_ID \([^)]*\)).*/\1/p' "$ROOT/cmake/third_party/ops-tensor.cmake")"
  [[ -n "$tag" ]] || { echo "Missing OPTENSOR_TAG_ID" >&2; exit 1; }
  cache="$ROOT/third_party/ops-tensor-$tag"
  if [[ ! -d "$cache/.git" ]]; then
    mkdir -p "$cache"
    git -C "$cache" init -q
    git -C "$cache" remote add origin https://gitcode.com/cann/ops-tensor.git
  fi
  if ! git -C "$cache" cat-file -e "$tag^{commit}" 2>/dev/null; then
    git -C "$cache" fetch --depth 1 origin "$tag"
  fi
  git -C "$cache" checkout --detach "$tag"
  git -C "$cache" submodule update --init --recursive --depth 1
fi

case "$(uname -m)" in
  x86_64) deb_arch=amd64; ubuntu=https://archive.ubuntu.com/ubuntu ;;
  aarch64) deb_arch=arm64; ubuntu=https://ports.ubuntu.com/ubuntu-ports ;;
  *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

deb_dir="$ROOT/third_party/debs"
mkdir -p "$deb_dir"
for pkg in \
  "libs/libsigsegv/libsigsegv2_2.13-1ubuntu3_$deb_arch.deb" \
  "g/gawk/gawk_5.1.0-1ubuntu0.2_$deb_arch.deb"; do
  dest="$deb_dir/${pkg##*/}"
  if [[ ! -f "$dest" ]]; then
    curl --fail --location --retry 3 --connect-timeout 30 --max-time 180 \
      --output "$dest.part" "$ubuntu/pool/main/$pkg"
    mv "$dest.part" "$dest"
  fi
done

python3 -m pip download --only-binary=:all: --python-version 3.12 \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple \
  --dest "$ROOT/third_party/wheels" 'setuptools>=40.8.0' wheel
