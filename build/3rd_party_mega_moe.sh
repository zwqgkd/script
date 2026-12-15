#!/usr/bin/env bash
set -euo pipefail

# Run on the networked host while ops-transformer is checked out to MegaMoE.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd -- "$SCRIPT_DIR/../../ops-transformer" && pwd -P)"
CACHE="$ROOT/third_party"
PKG="$CACHE/pkg"

cmake_ref() {
  local value
  value="$(sed -n "s/^[[:space:]]*set($2[[:space:]]*\\([^)]*\\)).*/\\1/p" "$1" | head -n 1)"
  [[ -n "$value" ]] || { echo "Missing $2 in $1 (is the MegaMoE branch checked out?)" >&2; exit 1; }
  printf '%s\n' "$value"
}

download() {
  local url="$1" dest="$2" hash="${3:-}"
  mkdir -p "$(dirname "$dest")"
  if [[ -s "$dest" ]]; then
    if [[ -z "$hash" ]] || printf '%s  %s\n' "$hash" "$dest" | sha256sum -c --status; then
      return
    fi
  fi
  curl --fail --location --retry 3 --connect-timeout 30 --max-time 600 \
    --output "$dest.part" "$url"
  [[ -s "$dest.part" ]] || { echo "Empty download: $url" >&2; exit 1; }
  if [[ -n "$hash" ]]; then
    printf '%s  %s\n' "$hash" "$dest.part" | sha256sum -c
  fi
  mv "$dest.part" "$dest"
}

ensure_repo() {
  local name="$1" url="$2" ref="$3" path="$4"
  if ! git -C "$path" rev-parse --git-dir >/dev/null 2>&1; then
    git clone "$url" "$path"
  fi
  if ! git -C "$path" cat-file -e "$ref^{commit}" 2>/dev/null; then
    git -C "$path" fetch --depth 1 origin "$ref"
  fi
  git -C "$path" checkout --detach "$ref"
}

opbase_tag="$(cmake_ref "$ROOT/cmake/third_party/opbase.cmake" OPBASE_TAG_ID)"
tensor_tag="$(cmake_ref "$ROOT/cmake/third_party/ops-tensor.cmake" OPTENSOR_TAG_ID)"
[[ "$opbase_tag" == 457c785379dbf4f830f097bcba5be8df030e3b35 ]] || {
  echo "Unexpected opbase ref $opbase_tag; check MegaMoE dependencies" >&2; exit 1;
}

download https://gitcode.com/cann-src-third-party/json/releases/download/v3.11.3/include.zip \
  "$PKG/include.zip" a22461d13119ac5c78f205d3df1db13403e58ce1bb1794edc9313677313f4a9d
download https://gitcode.com/cann-src-third-party/makeself/releases/download/release-2.5.0-patch1.0/makeself-release-2.5.0-patch1.tar.gz \
  "$PKG/makeself-release-2.5.0-patch1.tar.gz" bfa730a5763cdb267904a130e02b2e48e464986909c0733ff1c96495f620369a
download https://gitcode.com/cann-src-third-party/eigen/releases/download/5.0.0-h0.trunk/eigen-5.0.0.tar.gz \
  "$PKG/eigen-5.0.0.tar.gz" 93f7f0462988b934e632a9fba58af55192ffceae38e8f46233f4f62cb1e79370
download https://gitcode.com/cann-src-third-party/protobuf/releases/download/v25.1/protobuf-25.1.tar.gz \
  "$PKG/protobuf-25.1.tar.gz" 9bd87b8280ef720d3240514f884e56a712f2218f0d693b48050c836028940a42
download https://gitcode.com/cann-src-third-party/abseil-cpp/releases/download/20230802.1/abseil-cpp-20230802.1.tar.gz \
  "$PKG/abseil-cpp-20230802.1.tar.gz" 987ce98f02eefbaf930d6e38ab16aa05737234d7afbab2d5c4ea7adbe50c28ed

ensure_repo opbase https://gitcode.com/cann/opbase.git "$opbase_tag" "$CACHE/opbase"
ensure_repo ops-tensor https://gitcode.com/cann/ops-tensor.git "$tensor_tag" "$CACHE/ops-tensor-$tensor_tag"
git -C "$CACHE/ops-tensor-$tensor_tag" submodule update --init --recursive

case "$(uname -m)" in
  x86_64) deb_arch=amd64; ubuntu=https://archive.ubuntu.com/ubuntu ;;
  aarch64) deb_arch=arm64; ubuntu=https://ports.ubuntu.com/ubuntu-ports ;;
  *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac
download "$ubuntu/pool/main/libs/libsigsegv/libsigsegv2_2.13-1ubuntu3_$deb_arch.deb" \
  "$CACHE/debs/libsigsegv2_2.13-1ubuntu3_$deb_arch.deb"
download "$ubuntu/pool/main/g/gawk/gawk_5.1.0-1ubuntu0.2_$deb_arch.deb" \
  "$CACHE/debs/gawk_5.1.0-1ubuntu0.2_$deb_arch.deb"

python3 -m pip download --only-binary=:all: --python-version 3.12 \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple \
  --dest "$CACHE/wheels" build packaging setuptools wheel

echo "mega_moe dependencies ready in $CACHE"
