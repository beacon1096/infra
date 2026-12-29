# Parameterized Coder workspace OCI image builder shared by infra and infra-private.
{
  inputs,
  pkgs,
  talosctl,
  domainVars ? {
    SECRET_DOMAIN_01 = "example.invalid";
    SECRET_DOMAIN_02 = "alt.example.invalid";
  },
  homeConfig ? ../hosts/agents/coding/home.nix,
  imageName ? "172.16.87.51:5000/infrastructure/nix-fleet/coding-agent",
  substituters ? [
    "https://cache.nixos.org"
    "https://nix-community.cachix.org"
    "https://cache.numtide.com"
  ],
  trustedPublicKeys ? [
    "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    "nix-community.cachix.org-1:mB9xqQyK3k3k0mBf2j7a1oUczJ9xwYpR2CtX5QBYBCE="
    "cache.numtide.com-1:U0mE9AwWfcn3cFErm7dGd0nw3hEqNfYxckeeGJk2wJE="
  ],
  paseoRelayEndpoint ? null,
}:
let
  inherit (inputs) home-manager;
  lib = pkgs.lib;
  homeActivation = role: (home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    extraSpecialArgs = { inherit inputs; } // domainVars;
    modules = [
      homeConfig
      {
        home.enableNixpkgsReleaseCheck = false;
        beacoworks.agent.role = role;
      }
    ];
  }).activationPackage;
  copilotHomeActivation = homeActivation "copilot";
  autopilotHomeActivation = homeActivation "autopilot";
  # buildLayeredImage does not populate the nix DB, so HM activation's
  # nix-store --realise fails unless we register the baked closure at boot.
  nixDbRegistration = pkgs.closureInfo {
    rootPaths = [ copilotHomeActivation autopilotHomeActivation ];
  };
  coderAgent = pkgs.runCommand "coder-agent-2.31.2" {
    nativeBuildInputs = [ pkgs.gnutar pkgs.gzip ];
  } ''
    mkdir -p $out/bin
    tar -xzf ${pkgs.fetchurl {
      url = "https://github.com/coder/coder/releases/download/v2.31.2/coder_2.31.2_linux_amd64.tar.gz";
      hash = "sha256-vaOQmZXrelbamCPlhZwfkHbGLLUSSNbrL6VvhAvwnDY=";
    }}
    install -m 0755 coder $out/bin/coder-agent
    ln -s coder-agent $out/bin/coder
  '';
  paseoPackage = (import ./paseo { inherit inputs pkgs; }).withNodePty;
  nixLdLibraryPath = lib.makeLibraryPath (with pkgs; [
    zlib zstd stdenv.cc.cc curl openssl attr libssh bzip2 libxml2 acl
    libsodium util-linux xz systemd
  ]);
  nixRegistryJson = builtins.toJSON {
    version = 2;
    flakes =
      lib.optional (inputs ? nixpkgs && inputs.nixpkgs ? rev) {
        from = {
          type = "indirect";
          id = "nixpkgs";
        };
        to = {
          type = "github";
          owner = "NixOS";
          repo = "nixpkgs";
          rev = inputs.nixpkgs.rev;
        };
      }
      ++ lib.optional (inputs ? nixpkgs-unstable && inputs.nixpkgs-unstable ? rev) {
        from = {
          type = "indirect";
          id = "nixpkgs-unstable";
        };
        to = {
          type = "github";
          owner = "NixOS";
          repo = "nixpkgs";
          rev = inputs.nixpkgs-unstable.rev;
        };
      };
  };
  rootFiles = pkgs.runCommand "coding-agent-root-files" { } ''
    mkdir -p $out/etc/nix $out/etc/beacoworks $out/home/coder $out/root/.ssh $out/workspace
    ln -s /home/coder/.agents/docs $out/etc/beacoworks/agent
    ln -s /home/coder/.ssh/config $out/root/.ssh/config
    ln -s /home/coder/.ssh/known_hosts $out/root/.ssh/known_hosts
    mkdir -p $out/tmp && chmod 1777 $out/tmp
    mkdir -p $out/lib64
    ln -s ${pkgs.nix-ld}/libexec/nix-ld $out/lib64/ld-linux-x86-64.so.2
    cat > $out/etc/passwd <<'EOF'
    root:x:0:0:root:/root:/bin/bash
    coder:x:1000:1000:Coder:/home/coder:/bin/bash
    EOF
    cat > $out/etc/group <<'EOF'
    root:x:0:
    coder:x:1000:
    EOF
    # coder agent's clistat monitor exits if /etc/*-release is missing.
    cat > $out/etc/os-release <<'EOF'
    NAME=NixOS
    ID=nixos
    VERSION_ID="26.05"
    PRETTY_NAME="NixOS (coding-agent)"
    EOF
    cat > $out/etc/motd <<'EOF'
    Host: Coder OCI workspace (coding-agent)
    Agent docs: /etc/beacoworks/agent/INDEX.md (runtime: ~/.agents/docs/runtime.md)
    EOF
    cat > $out/etc/nix/nix.conf <<'EOF'
    experimental-features = nix-command flakes
    sandbox = false
    build-users-group =
    substituters = ${lib.concatStringsSep " " substituters}
    trusted-public-keys = ${lib.concatStringsSep " " trustedPublicKeys}
    EOF
    cat > $out/etc/nix/registry.json <<'EOF'
    ${nixRegistryJson}
    EOF
  '';
  paseoStartSnippet =
    if paseoRelayEndpoint != null then ''
      export PASEO_RELAY_ENDPOINT="${paseoRelayEndpoint}"
      export PASEO_RELAY_PUBLIC_ENDPOINT="$PASEO_RELAY_ENDPOINT"
      export PASEO_RELAY_USE_TLS=true
      export PASEO_RELAY_PUBLIC_USE_TLS=true
      rm -f "$PASEO_HOME/paseo.pid"
      paseo-server >"$HOME/.paseo-server.log" 2>&1 &
    '' else ''
      rm -f "$PASEO_HOME/paseo.pid"
      paseo-server --no-relay >"$HOME/.paseo-server.log" 2>&1 &
    '';
  entrypoint = pkgs.writeShellApplication {
    name = "coding-agent-entrypoint";
    runtimeInputs = with pkgs; [ bashInteractive coreutils ];
    text = ''
      set -euo pipefail

      export HOME="''${HOME:-/home/coder}"
      export USER="''${USER:-coder}"
      export SHELL="${pkgs.bashInteractive}/bin/bash"
      export CODER_WORKSPACE_DIR="''${CODER_WORKSPACE_DIR:-$HOME/workspace}"
      case "''${AGENT_ROLE-}" in
        copilot) homeActivation=${copilotHomeActivation} ;;
        autopilot) homeActivation=${autopilotHomeActivation} ;;
        *) echo "AGENT_ROLE must be copilot or autopilot" >&2; exit 1 ;;
      esac
      export PATH="/bin:$PATH"

      mkdir -p "$HOME" "$CODER_WORKSPACE_DIR" \
        /nix/var/nix/{db,gcroots,profiles,temproots,userpool} \
        "/nix/var/nix/profiles/per-user/$USER" \
        /nix/var/nix/gcroots/per-user/"$USER" \
        "$HOME/.local/state/nix/profiles" \
        "$HOME/.local/state/home-manager/gcroots" \
        "$HOME/.local/share/nix" \
        "$HOME/.config" "$HOME/.cache"

      # Key marker on the persistent volume to this image's HM generation so
      # image updates re-activate instead of leaving dangling profile symlinks.
      actMarker="$HOME/.hm-activated-$(basename "$homeActivation")"
      if [ ! -e "$actMarker" ]; then
        if [ ! -e /nix/var/nix/.db-loaded ]; then
          nix-store --load-db < ${nixDbRegistration}/registration
          touch /nix/var/nix/.db-loaded
        fi
        rm -f "$HOME"/.hm-activated-* "$HOME/.coding-agent-home-activated" 2>/dev/null || true
        "$homeActivation/activate"
        touch "$actMarker"
      fi

      hmPath="$HOME/.local/state/nix/profiles/home-manager/home-path"
      if [ -e "$hmPath/bin" ]; then
        export PATH="$hmPath/bin:$PATH"
      fi
      # shellcheck disable=SC1090,SC1091
      [ -e "$hmPath/etc/profile.d/hm-session-vars.sh" ] && \
        . "$hmPath/etc/profile.d/hm-session-vars.sh"

      tailscaleSocket="''${TS_SOCKET:-/tmp/tailscale/tailscaled.sock}"
      tailscalePid=""
      paseoPid=""
      commandPid=""

      # shellcheck disable=SC2329 # Invoked indirectly by the EXIT trap.
      cleanup() {
        set +e
        if [ -n "$tailscalePid" ]; then
          tailscale --socket="$tailscaleSocket" logout >/dev/null 2>&1
        fi
        [ -n "$paseoPid" ] && kill -TERM "$paseoPid" 2>/dev/null
        [ -n "$tailscalePid" ] && kill -TERM "$tailscalePid" 2>/dev/null
        [ -n "$paseoPid" ] && wait "$paseoPid" 2>/dev/null
        [ -n "$tailscalePid" ] && wait "$tailscalePid" 2>/dev/null
      }
      trap cleanup EXIT
      trap '[ -n "$commandPid" ] && kill -TERM "$commandPid" 2>/dev/null' TERM INT

      if [ -n "''${TS_AUTHKEY:-}" ]; then
        tailscaleStateDir=/tmp/tailscale/state
        mkdir -p "$(dirname "$tailscaleSocket")" "$tailscaleStateDir" "$HOME/.paseo"
        tailscaled \
          --tun=userspace-networking \
          --state=mem: \
          --statedir="$tailscaleStateDir" \
          --socket="$tailscaleSocket" \
          >"$HOME/.tailscaled.log" 2>&1 &
        tailscalePid=$!

        for _ in $(seq 1 60); do
          [ -S "$tailscaleSocket" ] && break
          kill -0 "$tailscalePid" 2>/dev/null
          sleep 1
        done
        [ -S "$tailscaleSocket" ] || {
          echo "tailscaled socket did not appear: $tailscaleSocket" >&2
          exit 1
        }

        tailscale --socket="$tailscaleSocket" up \
          --auth-key="$TS_AUTHKEY" \
          --hostname="''${TS_HOSTNAME:-coder-workspace}" \
          --accept-dns=false \
          --ssh

        export PASEO_HOME="''${PASEO_HOME:-$HOME/.paseo}"
        export PASEO_LISTEN="''${PASEO_LISTEN:-127.0.0.1:6767}"
        export PASEO_HOSTNAMES="''${PASEO_HOSTNAMES:-true}"
        ${paseoStartSnippet}
        paseoPid=$!

        for _ in $(seq 1 60); do
          curl --fail --silent http://127.0.0.1:6767/api/health >/dev/null && break
          kill -0 "$paseoPid" 2>/dev/null
          sleep 1
        done
        curl --fail --silent http://127.0.0.1:6767/api/health >/dev/null
        tailscale --socket="$tailscaleSocket" serve --bg \
          --tcp=6767 tcp://127.0.0.1:6767 \
          >"$HOME/.tailscale-serve.log" 2>&1 &
      fi

      cd "$CODER_WORKSPACE_DIR"
      if [ "$#" -eq 0 ]; then
        "$SHELL" -l &
      else
        "$@" &
      fi
      commandPid=$!
      set +e
      wait "$commandPid"
      commandStatus=$?
      set -e
      exit "$commandStatus"
    '';
  };
in
pkgs.dockerTools.buildLayeredImage {
  name = imageName;
  tag = "latest";
  contents = [
    rootFiles
    entrypoint
    coderAgent
    pkgs.bashInteractive
    pkgs.cacert
    pkgs.coreutils
    pkgs.curl
    pkgs.gnugrep
    pkgs.gnused
    pkgs.gnutar
    pkgs.gzip
    pkgs.git
    pkgs.fluxcd
    pkgs.kubectl
    pkgs.lbzip2
    pkgs.nix
    pkgs.openssh
    pkgs.procps
    pkgs.sops
    talosctl
    pkgs.tailscale
    paseoPackage
  ];
  config = {
    Entrypoint = [ "/bin/coding-agent-entrypoint" ];
    WorkingDir = "/home/coder/workspace";
    Env = [
      "HOME=/home/coder"
      "USER=coder"
      "NIX_SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
      "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
      "NIX_LD=${pkgs.stdenv.cc.bintools.dynamicLinker}"
      "NIX_LD_LIBRARY_PATH=${nixLdLibraryPath}"
    ];
  };
}
