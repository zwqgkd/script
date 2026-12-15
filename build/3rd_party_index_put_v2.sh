#!/usr/bin/env bash
set -euo pipefail

# Run on the host with network access.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
WORKSPACE="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"
ROOT="$WORKSPACE/ops-nn"
DOWNLOAD_DIR="$ROOT/scripts/tools/cann_3rd_lib_path_download"

mkdir -p "$DOWNLOAD_DIR"

cmake_ref() {
  local value
  value="$(sed -n "s/^[[:space:]]*set($2[[:space:]]*\\([^)]*\\)).*/\\1/p" "$1" | head -n 1)"
  value="${value#\"}"
  value="${value%\"}"
  [[ -n "$value" ]] || { echo "Missing $2 in $1" >&2; exit 1; }
  printf '%s\n' "$value"
}

ensure_repo() {
  local name="$1" url="$2" ref="$3" path="$DOWNLOAD_DIR/$1"
  if [[ ! -d "$path/.git" ]]; then
    git clone "$url" "$path"
  fi
  if ! git -C "$path" cat-file -e "$ref^{commit}" 2>/dev/null; then
    git -C "$path" fetch --depth 1 origin "$ref"
  fi
  git -C "$path" checkout --detach "$ref"
}

download_artifact() {
  local url="$1" relative_path="$2" hash="$3"
  local dest="$DOWNLOAD_DIR/$relative_path"
  mkdir -p "$(dirname "$dest")"
  if [[ -f "$dest" ]] && printf '%s  %s\n' "$hash" "$dest" | sha256sum -c --status; then
    return
  fi
  curl --fail --location --retry 3 --connect-timeout 30 --max-time 180 \
    --output "$dest.part" "$url"
  printf '%s  %s\n' "$hash" "$dest.part" | sha256sum -c
  mv "$dest.part" "$dest"
}

cmake_tag="$(cmake_ref "$ROOT/cmake/third_party/fetch_cann_cmake.cmake" CANN_CMAKE_TAG)"
opbase_tag="$(cmake_ref "$ROOT/cmake/third_party/opbase.cmake" OPBASE_TAG_ID)"
ops_tensor_tag="$(cmake_ref "$ROOT/cmake/third_party/ops-tensor.cmake" OPTENSOR_TAG_ID)"
[[ "$cmake_tag" == master-066 ]] || {
  echo "Update third-party artifact versions for cann-cmake $cmake_tag" >&2
  exit 1
}

ensure_repo cann-cmake https://gitcode.com/cann/cmake.git "$cmake_tag"
ensure_repo opbase https://gitcode.com/cann/opbase.git "$opbase_tag"
ensure_repo ops-tensor https://gitcode.com/cann/ops-tensor.git "$ops_tensor_tag"
git -C "$DOWNLOAD_DIR/ops-tensor" submodule update --init --recursive

obs=https://cann-3rd.obs.cn-north-4.myhuaweicloud.com
download_artifact "$obs/json/json-3.12.0.tar.gz" json-3.12.0.tar.gz \
  4b92eb0c06d10683f7447ce9406cb97cd4b453be18d7279320f7b2f025c10187
download_artifact "$obs/abseil-cpp/abseil-cpp-20230802.1.tar.gz" abseil-cpp-20230802.1.tar.gz \
  987ce98f02eefbaf930d6e38ab16aa05737234d7afbab2d5c4ea7adbe50c28ed
download_artifact https://gitcode.com/cann-src-third-party/abseil-cpp/releases/download/20230802.1-h0/backport-CVE-2025-0838.patch \
  patch/backport-CVE-2025-0838.patch a4e4ef6fc4f4c1ed871a3472c5e650068aaadaad2adfef2c8ccb00918bb36d8c
download_artifact "$obs/eigen/eigen-5.0.0.tar.gz" eigen-5.0.0.tar.gz \
  93f7f0462988b934e632a9fba58af55192ffceae38e8f46233f4f62cb1e79370
download_artifact "$obs/googletest/googletest-1.14.0.tar.gz" googletest-1.14.0.tar.gz \
  8ad598c73ad796e0d8280b082cebd82a630d73e73cd3c70057938a6501bba5d7
download_artifact "$obs/protobuf/protobuf-25.1.tar.gz" protobuf-25.1.tar.gz \
  9bd87b8280ef720d3240514f884e56a712f2218f0d693b48050c836028940a42
download_artifact "$obs/makeself/makeself-release-2.5.0.tar.gz" makeself-release-2.5.0.tar.gz \
  705d0376db9109a8ef1d4f3876c9997ee6bed454a23619e1dbc03d25033e46ea
download_artifact "$obs/makeself/fix/makeself-2.5.0.patch" patch/makeself-2.5.0.patch \
  0ecac3fe200221353322626900d5257a59d98347f83653b98456e08475994486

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

deb_dir="$ROOT/third_party/debs"
mkdir -p "$deb_dir"
download_deb() {
  local url="$1" name="$2" hash="$3" dest="$deb_dir/$2"
  if [[ -f "$dest" ]] && printf '%s  %s\n' "$hash" "$dest" | sha256sum -c --status; then
    return
  fi
  curl --fail --location --retry 3 --connect-timeout 30 --max-time 180 \
    --output "$dest.part" "$url"
  printf '%s  %s\n' "$hash" "$dest.part" | sha256sum -c
  mv "$dest.part" "$dest"
}

download_deb "$ubuntu/pool/universe/d/dos2unix/dos2unix_7.4.2-2_$deb_arch.deb" \
  "dos2unix_7.4.2-2_$deb_arch.deb" "$dos2unix_hash"
download_deb "$ubuntu/pool/universe/p/pigz/pigz_2.6-1_$deb_arch.deb" \
  "pigz_2.6-1_$deb_arch.deb" "$pigz_hash"

python3 -m pip download --only-binary=:all: --python-version 3.12 \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple \
  --dest "$ROOT/third_party/wheels" -r "$ROOT/requirements.txt" \
  'scipy==1.14.1' build packaging setuptools wheel
