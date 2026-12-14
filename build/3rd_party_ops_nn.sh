#!/usr/bin/env bash
set -euo pipefail

# Run on the host with network access.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
WORKSPACE="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"
ROOT="$WORKSPACE/ops-nn"
DOWNLOAD_DIR="$ROOT/scripts/tools/cann_3rd_lib_path_download"

# The upstream downloader reads cann-cmake through third_party.
mkdir -p "$ROOT/third_party" "$DOWNLOAD_DIR"
if [[ ! -e "$ROOT/third_party/cann-cmake" && ! -L "$ROOT/third_party/cann-cmake" ]]; then
  ln -s "$DOWNLOAD_DIR/cann-cmake" "$ROOT/third_party/cann-cmake"
fi
python3 "$ROOT/scripts/tools/third_lib_download.py"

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
