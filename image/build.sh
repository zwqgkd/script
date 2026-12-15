#!/usr/bin/env bash
set -euo pipefail

image_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
workspace_dir="${WORKSPACE_DIR:-$(cd -- "$image_dir/../.." && pwd -P)}"
script_root="$(basename -- "$(dirname -- "$image_dir")")"
image_arch="${TARGET_PLATFORM:-$(uname -m)}"
image_arch="${image_arch##*/}"
case "$image_arch" in
    x86_64) image_arch=amd64 ;;
    aarch64) image_arch=arm64 ;;
esac

build_args=(
    --progress=plain
    --file "$image_dir/Dockerfile"
    --tag "${IMAGE_TAG:-sglang-kda-runtime:$image_arch}"
    --build-arg "SCRIPT_ROOT=$script_root"
)
if [[ -n "${TARGET_PLATFORM:-}" ]]; then
    build_args+=(--platform "$TARGET_PLATFORM")
fi

DOCKER_BUILDKIT=1 docker build "${build_args[@]}" "$workspace_dir"
