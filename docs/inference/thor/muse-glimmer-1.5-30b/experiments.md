# Thor Muse-Glimmer-1.5-30B-NVFP4 (Basalt v0.11.0 sm_110)

[Thor 推理概览](../README.md) · [Basalt v0.12.0 去拒答适配器实测记录](adapters-v0.12.0.md)

## Summary

`thor-basalt.service` runs `Muse-Glimmer-1.5-30B-NVFP4.basalt` on Jetson AGX Thor (120W, `sm_110`) using patched `jesdga95/basalt` v0.11.0 (`14a54d7`). The local container image `thor-basalt:v0.11.0-sm110` (`sha256:1db80ea24bfbea8d9a1673ed9a060d94eee7e65a9a05b426a60e4d5b740cc9f5`) adds Thor `sm_110` compilation, native `cuBLASLt` `tcgen05` NVFP4 prefill fast paths, and per-session `current_date` pinning so multi-turn sessions keep prefix cache across midnight.

## Runtime Profile

- Artifact: `jesdga/Muse-Glimmer-1.5-Basalt` (`Muse-Glimmer-1.5-30B-NVFP4.basalt`, `19,307,681,408` bytes, SHA256 `81e22de281e86879333edc91f5a0b1c9e0bbd98c58f9a6da013921260cab385e`)
- Service: `thor-basalt.service` with `thor-basalt-memwatch.service` (defined in `hosts/personal/fixed/thor/basalt.nix`)
- Engine flags: `kv=int8`, `max-context=262144`, `max-running=8`, `vision=dynamic`, `ram-reserve-mib=14336`
- Endpoint: `127.0.0.1:8890` via `--network=host`, exposed over Tailscale by `thor-inference-proxy.service` (`100.88.133.23:8889`)
- Model alias: `Muse-Glimmer-1.5-30B-NVFP4` (LiteLLM route `thor/muse-glimmer-1.5-30b`)

## Controlled Benchmark on Thor 120W (`measured`)

| Metric | Measured Result |
|---|---|
| Weight load time | `3 s` |
| Peak unified memory | `27.19 GiB` (`~94 GiB` free) |
| Spec-off dense decode (`--spec 0`) | `16.3–16.4 tok/s` (96% of 269.1 GB/s DRAM bandwidth) |
| Single-stream decode (`c1`, 6 reps) | median `48.03 tok/s` (range `32.70–63.24 tok/s`) |
| Concurrent decode (`c4` / `c8`) | `93.70 tok/s` / `143.30 tok/s` |
| Prefill (`2.9K` / `21.7K` / `86.2K` / `220.8K`) | `1,953` / `2,029` / `1,332` / `781 tok/s` |
| 3-way cache isolation | `99.4%` prefix hit, `0.244 s` TTFT |
| GPU parity suite (6 tests) | `6/6 PASS` (`cuBLASLt` `257 TFLOP/s` down, `187 TFLOP/s` gate+up) |
| Acceptance gates | `7/7 PASS` |

## Live Homelab Patrol Validation (`measured`)

Three production patrol runs completed during the runtime trial before promotion (`2026-12-25` and `2026-12-26`), compared against the `Qwen3.8-Flash-Next` baseline (`106` completed runs from `2026-10-20` to `2026-12-24`: median `15.56 min`, mean `19.53 min`, 09:00 CST median `17.17 min`, 21:00 CST median `14.35 min`):

| Run | Duration | Patrol Requests | Peak Prompt | Cache Hit | Median Decode | Notes |
|---|---:|---:|---:|---:|---:|---|
| `2026-12-25 11:54` manual | `12.08 min` | `37/37` | `37,075` | `96.3%` | `55.7 tok/s` | Concurrent `opencode` up to `151K` (`19/19` OK) |
| `2026-12-25 21:00` schedule | `13.80 min` | `29/29` | `50,342` | `94.4%` | `57.5 tok/s` | Concurrent `opencode` `124K–189K` cold prefill caused `3` client cancellations at 300s |
| `2026-12-26 09:00` schedule | `10.62 min` | `37/37` | `45,473` | `96.4%` | `57.5 tok/s` | Concurrent `opencode` up to `202,936` (`13/13` OK, `77.4%` cache hit) |

## Tailscale PMTU Safeguard

Thor and the Wanxiang Tailscale egress proxy (`ts-thor-inference`) currently traverse a subnet-routed path with underlay PMTU `1280`, capping inner `tailscale0` packets at `1208` bytes. Full-MSS `1228`-byte TCP bursts from `basalt` hit that blackhole when `tailscale0` remained at MTU `1280`.

`hosts/personal/fixed/thor/configuration.nix` persists `net.ipv4.tcp_mtu_probing = 1` alongside a udev rule and `thor-tailscale-mtu.service` that clamp `tailscale0` to MTU `1200` across reboots and `tailscaled` restarts. Remove the MTU clamp after the `ip rule` transport-recursion fix eliminates the subnet-routed outer tunnel.

## Rollback to TensorFold

`thor-tensorfold.service` remains installed as an explicit-start conflicting unit.

```bash
systemctl start thor-tensorfold.service
```
