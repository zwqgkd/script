#!/usr/bin/env bash
set -euo pipefail

# Run on the host with network access.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd -- "$SCRIPT_DIR/../../ops-transformer" && pwd -P)"

if [[ -f "$ROOT/scripts/download_3rd_party.sh" ]]; then
  bash "$ROOT/scripts/download_3rd_party.sh"
else
  # MegaMoE's downloader saves archives beside itself; CMake reads third_party/pkg.
  if [[ ! -f "$ROOT/third_party/makeself/makeself.sh" || ! -d "$ROOT/third_party/eigen" ]]; then
    if ! python3 "$ROOT/scripts/tools/third_lib_download.py"; then
      echo "Third-party download failed; copy a populated third_party cache from a connected host." >&2
      exit 1
    fi
    mkdir -p "$ROOT/third_party/pkg"
    for file in \
      googletest-1.14.0.tar.gz include.zip \
      makeself-release-2.5.0-patch1.tar.gz pybind11-2.13.6.tar.gz \
      eigen-5.0.0.tar.gz protobuf-25.1.tar.gz \
      abseil-cpp-20230802.1.tar.gz; do
      cp "$ROOT/scripts/tools/$file" "$ROOT/third_party/pkg/$file"
    done
    if [[ ! -e "$ROOT/third_party/opbase" ]]; then
      [[ -d "$ROOT/scripts/tools/opbase/.git" ]] || { echo "Missing opbase source" >&2; exit 1; }
      ln -s ../scripts/tools/opbase "$ROOT/third_party/opbase"
    fi
  fi

  # The ops-tensor cache name includes the exact commit required by MegaMoE.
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
