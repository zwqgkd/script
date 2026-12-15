#!/usr/bin/env bash
set -euo pipefail

image_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
workspace_dir="${WORKSPACE_DIR:-$(cd -- "$image_dir/../.." && pwd -P)}"
script_root="$(basename -- "$(dirname -- "$image_dir")")"
case "$(uname -m)" in
    x86_64|amd64) image_arch=amd64 ;;
    aarch64|arm64) image_arch=arm64 ;;
    *) echo "Unsupported host architecture: $(uname -m)" >&2; exit 1 ;;
esac

if [[ -n "${TARGET_PLATFORM:-}" && "$TARGET_PLATFORM" != "linux/$image_arch" ]]; then
    echo "This Docker builder can only build linux/$image_arch on this host" >&2
    exit 1
fi

context_dir="$(mktemp -d)"
trap 'rm -rf -- "$context_dir"' EXIT

mkdir -p "$context_dir/$script_root/build" "$context_dir/$script_root/patch" \
    "$context_dir/sglang" "$context_dir/ops-nn" \
    "$context_dir/ops-transformer-kda" "$context_dir/ops-transformer/torch_extension"
cp "$image_dir/Dockerfile" "$context_dir/Dockerfile"
cp "$workspace_dir/$script_root/"{install_whl.sh,run_pd.sh,env.sh} "$context_dir/$script_root/"
cp "$workspace_dir/$script_root/patch/cannbot-dsl-kda.patch" "$context_dir/$script_root/patch/"
cp "$workspace_dir/$script_root/build/"{install_index_put_v2.sh,install_kda.sh,install_megamoe.sh} "$context_dir/$script_root/build/"
cp -R "$workspace_dir/sglang/python" "$context_dir/sglang/"
cp -R "$workspace_dir/ops-nn/build_out" "$context_dir/ops-nn/"
cp -R "$workspace_dir/ops-transformer-kda/build_out" "$context_dir/ops-transformer-kda/"
cp -R "$workspace_dir/ops-transformer/build_out" "$context_dir/ops-transformer/"
cp -R "$workspace_dir/ops-transformer/torch_extension/dist" "$context_dir/ops-transformer/torch_extension/"

build_args=(--tag "${IMAGE_TAG:-sglang-kda-runtime:$image_arch}" --build-arg "SCRIPT_ROOT=$script_root")
for proxy_name in http_proxy https_proxy ftp_proxy HTTP_PROXY HTTPS_PROXY FTP_PROXY no_proxy NO_PROXY; do
    if [[ -n "${!proxy_name:-}" ]]; then
        build_args+=(--build-arg "$proxy_name=${!proxy_name}")
    fi
done

DOCKER_BUILDKIT=0 docker build "${build_args[@]}" "$context_dir"
