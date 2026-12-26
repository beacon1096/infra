# Local Thor sm_110 image for Basalt v0.11.0 (upstream commit 14a54d7) with
# basalt-v0.11.0-thor-sm110.patch applied and compiled inside the pinned base
# runtime image. Build on Thor with `--pull=false`:
#   docker build --pull=false -t thor-basalt:v0.11.0-sm110 <context>
FROM registry.lazycat.cloud/catdogai/qwen38-flash-next-tensorfold:runtime-thor-zig-0.2.4

LABEL org.opencontainers.image.title="thor-basalt" \
      org.opencontainers.image.version="0.11.0-sm110" \
      org.opencontainers.image.source="https://github.com/jesdga95/basalt" \
      basalt.upstream_commit="14a54d7"

COPY basalt /opt/basalt
WORKDIR /opt/basalt
ENTRYPOINT []
CMD ["python3", "-m", "serve.server", "--engine-bin", "/opt/basalt/bin/basalt"]
