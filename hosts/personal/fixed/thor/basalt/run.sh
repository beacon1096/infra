#!/usr/bin/env bash
set -euo pipefail

container=thor-basalt
image=sha256:f23724a30278731e3b25e0685a9fa239916e8072dca1fa8157902a3ad074c262
: "${RUNTIME_DIR:?Set RUNTIME_DIR to the unit runtime directory}"
: "${INVOCATION_ID:?Run through the managed systemd unit}"
[[ "$INVOCATION_ID" =~ ^[0-9a-f]{32}$ ]]
cid_file="$RUNTIME_DIR/container-$INVOCATION_ID.cid"
cfg_file="$RUNTIME_DIR/config-$INVOCATION_ID.json"
case "${1:-run}" in
    cleanup)
        if [[ -f "$cid_file" ]]; then
            cid=$(< "$cid_file")
            [[ "$cid" =~ ^[0-9a-f]{64}$ ]]
            if docker container inspect "$cid" >/dev/null 2>&1; then
                docker stop --time 15 "$cid" || true
                docker rm --force "$cid" >/dev/null 2>&1 || true
            fi
            rm -f "$cid_file"
        fi
        rm -f "$cfg_file"
        exit 0
        ;;
    run) ;;
    *) printf 'Usage: %s [run|cleanup]\n' "$0" >&2; exit 2 ;;
esac

: "${MODEL_ROOT:?Set MODEL_ROOT to the verified artifact directory}"
: "${CACHE_DIR:?Set CACHE_DIR to the writable runtime cache}"
: "${PARALLEL:=8}"
: "${PORT:=8890}"
: "${SERVED_MODEL_NAME:=Muse-Glimmer-1.5-30B-NVFP4}"
: "${UNCENSORED_MODEL_NAME:=Muse-Glimmer-1.5-30B-NVFP4-uncensored}"
[[ "$PARALLEL" =~ ^[1-8]$ ]]
[[ "$PORT" =~ ^[0-9]+$ ]]
test -d "$RUNTIME_DIR"
test ! -e "$RUNTIME_DIR/memory-stop"
docker image inspect "$image" --format '{{json .}}' |
    jq -e --arg image "$image" '.Id == $image and .Architecture == "arm64" and .Os == "linux"' >/dev/null

python3 - "$MODEL_ROOT" <<'PY'
import hashlib
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
expected = "8bc633b430e07ac18451146e213c9514d6beaac03c1bccb6623eb1da1bc9f327"
body = (root / "model-manifest.json").read_bytes()
if hashlib.sha256(body).hexdigest() != expected:
    sys.exit("Model manifest SHA256 mismatch")
manifest = json.loads(body)
marker = json.loads((root / "prepared.json").read_bytes())
required = {
    "phase": "verified",
    "repository": "jesdga/Muse-Glimmer-1.5-Basalt",
    "file": "Muse-Glimmer-1.5-30B-NVFP4.basalt",
    "size": 19307681408,
    "sha256": "81e22de281e86879333edc91f5a0b1c9e0bbd98c58f9a6da013921260cab385e",
    "manifest_sha256": expected,
}
if any(marker.get(key) != value for key, value in required.items()):
    sys.exit("Model verification marker does not match the pinned artifact")
for key in ("repository", "file", "size", "sha256"):
    if manifest.get(key) != required[key]:
        sys.exit(f"Model manifest field mismatch: {key}")
model_dir = (root / "model").resolve(strict=True)
model_file = (model_dir / required["file"]).resolve(strict=True)
if not model_file.is_relative_to(model_dir) or not model_file.is_file():
    sys.exit("Missing model artifact")
if model_file.stat().st_size != required["size"]:
    sys.exit("Model artifact size mismatch")

adapter_dir = (root / "adapters").resolve(strict=True)
adapter_file = (adapter_dir / "Muse-Glimmer-1.5-30B-refusal-direction.gguf").resolve(strict=True)
if not adapter_file.is_relative_to(adapter_dir) or not adapter_file.is_file():
    sys.exit("Missing refusal-direction adapter artifact")
adapter_bytes = adapter_file.read_bytes()
if len(adapter_bytes) != 1360256:
    sys.exit("Adapter artifact size mismatch")
if hashlib.sha256(adapter_bytes).hexdigest() != "9665431790c4797100c66a4c48a0e548ee8cb06e43db078e3841bfbdd9d165fe":
    sys.exit("Adapter artifact SHA256 mismatch")
PY

if ! awk '/^MemAvailable:/ { found=1; available=$2 }
    END { exit !(found && available >= 32*1048576) }' /proc/meminfo; then
    printf 'Refusing load: at least 32 GiB MemAvailable is required\n' >&2
    exit 1
fi
if docker container inspect "$container" >/dev/null 2>&1; then
    printf 'Refusing load: container %s already exists; clean it explicitly\n' "$container" >&2
    exit 1
fi
install -d -m 0700 "$CACHE_DIR/cache" "$CACHE_DIR/nv"

jq -n \
    --arg alias "$SERVED_MODEL_NAME" \
    --arg uncensored_alias "$UNCENSORED_MODEL_NAME" \
    --argjson max_running "$PARALLEL" \
    --argjson port "$PORT" \
    '{
      version: 2,
      models: [
        {
          model: "/model/Muse-Glimmer-1.5-30B-NVFP4.basalt",
          alias: $alias,
          kv: "int8",
          "max-context": 262144,
          "max-running": $max_running,
          vision: "dynamic"
        },
        {
          alias: $uncensored_alias,
          base: $alias,
          adapter: {
            file: "/adapters/Muse-Glimmer-1.5-30B-refusal-direction.gguf",
            mode: "project",
            "decode-only": true
          }
        }
      ],
      engine: {
        "ram-reserve-mib": 14336
      },
      server: {
        host: "127.0.0.1",
        port: $port,
        "allowed-host": [
          "thor-inference.ai.svc.cluster.local",
          "thor-inference.ai.svc",
          "thor-inference",
          "thor.tail5d550.ts.net"
        ]
      }
    }' > "$cfg_file"
chmod 0644 "$cfg_file"

exec docker run --rm --name "$container" --pull=never \
    --cidfile="$cid_file" --init \
    --network=host \
    --device=nvidia.com/gpu=all --shm-size=8g --memory=108g --memory-swap=108g \
    --ulimit memlock=-1 --ulimit stack=67108864 \
    --env HF_HUB_OFFLINE=1 --env TRANSFORMERS_OFFLINE=1 \
    --env CUDA_CACHE_PATH=/cache/nv \
    --mount "type=bind,src=$MODEL_ROOT/model,dst=/model,readonly" \
    --mount "type=bind,src=$MODEL_ROOT/adapters,dst=/adapters,readonly" \
    --mount "type=bind,src=$cfg_file,dst=/run/basalt/config.json,readonly" \
    --mount "type=bind,src=$CACHE_DIR/cache,dst=/cache" \
    --mount "type=bind,src=$CACHE_DIR/nv,dst=/cache/nv" \
    "$image" python3 -m serve.server --engine-bin /opt/basalt/bin/basalt --config /run/basalt/config.json
