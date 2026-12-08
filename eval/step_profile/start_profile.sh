#!/usr/bin/env bash
# Step 2: capture a timed window while benchmark traffic is running.
set -euo pipefail

SERVER_BASE="${SERVER_BASE:-http://127.0.0.1:30000}"
PROFILE_ROOT="${PROFILE_ROOT:-/mnt/glm/output/step_profile}"
PROFILE_NAME="${PROFILE_NAME:-}"
PROFILE_SECONDS="${PROFILE_SECONDS:-2}"
SGLANG_ADMIN_API_KEY="${SGLANG_ADMIN_API_KEY:-glm}"
START_TIMEOUT="${START_TIMEOUT:-1800}"
STOP_TIMEOUT="${STOP_TIMEOUT:-1800}"

if (( $# > 0 )); then
    cat <<EOF
Usage: bash $0 [--help]
Start profiling, wait PROFILE_SECONDS, then stop profiling.

Current settings (environment variables):
  SERVER_BASE            ${SERVER_BASE}
  PROFILE_SECONDS        ${PROFILE_SECONDS} (seconds; must be > 0)
  PROFILE_ROOT           ${PROFILE_ROOT} (writable path on the Worker)
  PROFILE_NAME           ${PROFILE_NAME:-auto} (label; MTP suffix is added automatically)
  SGLANG_ADMIN_API_KEY   used for profiler requests (default: glm)
  START_TIMEOUT          ${START_TIMEOUT} seconds
  STOP_TIMEOUT           ${STOP_TIMEOUT} seconds
EOF
    if (( $# == 1 )) && [[ "$1" == -h || "$1" == --help ]]; then exit 0; fi
    exit 2
fi

if [[ ! "$PROFILE_SECONDS" =~ ^([0-9]+([.][0-9]+)?|[.][0-9]+)$ ]] || [[ ! "$PROFILE_SECONDS" =~ [1-9] ]]; then
    echo "ERROR: PROFILE_SECONDS must be greater than zero." >&2
    exit 2
fi
if [[ "$PROFILE_ROOT" != /* ]]; then
    echo "ERROR: PROFILE_ROOT must be an absolute path writable by the Worker." >&2
    exit 2
fi

admin_request() {
    curl --noproxy '*' --fail --silent --show-error --connect-timeout 10 \
        -H "Authorization: Bearer ${SGLANG_ADMIN_API_KEY}" "$@"
}

# Read the actual Worker configuration for naming; no client-side P/D mode is needed.
SERVER_INFO=$(admin_request --max-time 30 "${SERVER_BASE%/}/server_info")
SERVER_META=$(python3 - "$SERVER_INFO" "$PROFILE_NAME" <<'PY'
import json
import re
import sys
from pathlib import PurePosixPath

try:
    info = json.loads(sys.argv[1])
    args = info.get("server_args", info)
    if not isinstance(args, dict):
        raise ValueError("server_args is not an object")
except (TypeError, ValueError, AttributeError) as exc:
    sys.exit(f"ERROR: invalid /server_info response: {exc}")

mode = args.get("disaggregation_mode")
backend = args.get("disaggregation_transfer_backend")
if mode not in (None, "null", "prefill", "decode"):
    sys.exit(f"ERROR: unknown disaggregation_mode in /server_info: {mode}")
model = str(args.get("model_path") or "").rstrip("/")
if not model:
    sys.exit("ERROR: /server_info has no model_path; cannot identify the Worker.")

if "speculative_algorithm" not in args:
    suffix = "_mtp_unknown"
    print("WARNING: /server_info has no speculative_algorithm; MTP state is unknown.", file=sys.stderr)
else:
    algorithm = str(args.get("speculative_algorithm") or "").strip().upper()
    draft = str(args.get("speculative_draft_model_path") or "").rstrip("/")
    native_draft = not draft or PurePosixPath(model) == PurePosixPath(draft)
    if algorithm in ("", "NONE", "DISABLED"):
        suffix = "_no_mtp"
    elif algorithm in ("NEXTN", "FROZEN_KV_MTP") or (algorithm == "EAGLE" and native_draft):
        suffix = "_mtp"
    else:
        suffix = "_spec_" + re.sub(r"[^a-z0-9]+", "_", algorithm.lower()).strip("_")

if mode in (None, "null") and args.get("disable_radix_cache") is True:
    print("WARNING: Radix Cache is disabled; shared-prefix traffic cannot hit the cache.", file=sys.stderr)

default_label = {
    None: "single", "null": "single", "prefill": "pd_prefill",
    "decode": "pure_decode" if backend == "fake" else "pd_decode",
}[mode]
base = sys.argv[2] or f"{PurePosixPath(model).name}_{default_label}"
base = re.sub(r"_(?:no_mtp|mtp|mtp_unknown|spec_[a-z0-9_]+)$", "", base)
if not base or any(char in base for char in ("/", "\\", "\n", "\r")):
    sys.exit("ERROR: PROFILE_NAME must be a non-empty directory name without path separators.")
print(base + suffix)
print(PurePosixPath(model).name)
print(mode or "null")
print(backend or "none")
if suffix.startswith("_spec_"):
    print(f"other speculative algorithm ({algorithm})")
else:
    print({"_mtp": "enabled", "_no_mtp": "disabled", "_mtp_unknown": "unknown"}[suffix])
PY
)
mapfile -t META_LINES <<< "$SERVER_META"
RUN_NAME="${META_LINES[0]}"
SERVER_MODEL="${META_LINES[1]}"
SERVER_MODE="${META_LINES[2]}"
TRANSFER_BACKEND="${META_LINES[3]}"
MTP_STATE="${META_LINES[4]}"

OUTPUT_DIR="${PROFILE_ROOT%/}/${RUN_NAME}_sec${PROFILE_SECONDS}_$(date +%Y%m%d_%H%M%S)_$$"
# Encode paths safely, including spaces and quotes.
PAYLOAD=$(python3 - "$OUTPUT_DIR" <<'PY'
import json
import sys

print(json.dumps({
    "output_dir": sys.argv[1],
    "activities": ["CPU", "GPU"],
    "merge_profiles": True,
    "profile_by_stage": False,
    "with_stack": False,
    "record_shapes": True,
}))
PY
)

PROFILE_STARTED=0
stop_profiler() {
    if (( PROFILE_STARTED )); then
        echo "Stopping profiler..."
        if ! admin_request --max-time "$STOP_TIMEOUT" -X POST "${SERVER_BASE%/}/stop_profile" >/dev/null; then
            return 1
        fi
        PROFILE_STARTED=0
    fi
}

cleanup() {
    local status=$?
    trap - EXIT
    if (( PROFILE_STARTED )); then
        echo "WARNING: capture ended early; attempting to stop the profiler." >&2
        if ! stop_profiler; then
            echo "ERROR: failed to stop the profiler. Check Worker logs and call /stop_profile manually." >&2
            status=1
        fi
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "Profile configuration"
printf '  %-16s %s\n' \
    "Worker" "${SERVER_BASE%/}" \
    "Model" "$SERVER_MODEL" \
    "Service mode" "$SERVER_MODE" \
    "Transfer backend" "$TRANSFER_BACKEND" \
    "MTP" "$MTP_STATE" \
    "Duration" "${PROFILE_SECONDS} seconds" \
    "Trace directory" "$OUTPUT_DIR"
echo "Starting profiler..."
if ! admin_request --max-time "$START_TIMEOUT" -X POST \
    "${SERVER_BASE%/}/start_profile" -H 'Content-Type: application/json' -d "$PAYLOAD" >/dev/null; then
    echo "ERROR: /start_profile failed. If capture started despite the error, check Worker logs and stop it manually." >&2
    exit 1
fi
PROFILE_STARTED=1
echo "Capturing for ${PROFILE_SECONDS} seconds..."
sleep "$PROFILE_SECONDS"
stop_profiler
echo "Capture stopped. Check Worker logs and the trace directory for export completion."
