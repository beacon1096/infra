{
  description = "Beacon's multi-platform Nix configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    pi-nixpkgs.url = "github:NixOS/nixpkgs/1e69be93f90631933f1b6cb823bc985c152d2575";

    nixpkgs-thor.url = "github:NixOS/nixpkgs/d58a46e3bc02d91ebe04667f8397752a749c0024";
    home-manager-thor = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs-thor";
    };
    jetpack-nixos = {
      url = "github:anduril/jetpack-nixos/babe3e5558ca130985c9461d0e59bbbebbc43564";
      inputs.nixpkgs.follows = "nixpkgs-thor";
    };

    # Aurora Silicon NixOS for Apple Silicon (keep its own nixpkgs pin for glibc & binary cache parity).
    aurora.url = "github:aurora-silicon/nixos-aurora/channel-testing";
    home-manager-aurora = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "aurora/nixpkgs";
    };

    nix-darwin = {
      url = "github:LnL7/nix-darwin/nix-darwin-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    beacon-nur-packages = {
      url = "github:beacon1096/nur-packages";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    strata-file-manager = {
      url = "github:lgse/strata/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    nix-openclaw = {
      url = "github:openclaw/nix-openclaw";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    # NixOS hardware quirks (Surface kernel, firmware, etc.)
    nixos-hardware.url = "github:NixOS/nixos-hardware";

    # SteamOS-like gaming mode for NixOS (Steam Deck UI, Gamescope session)
    jovian-nixos = {
      url = "github:Jovian-Experiments/Jovian-NixOS/628c0e0da28155a50151cdae09a9dae8f618bed9";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-cachyos-kernel.url = "github:xddxdd/nix-cachyos-kernel/release";

    llmAgents.url = "github:numtide/llm-agents.nix";

    codex-desktop-linux.url = "github:ilysenko/codex-desktop-linux";

    comin = {
      url = "github:nlewo/comin";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    bootvine = {
      url = "git+https://codeberg.org/wvhulle/bootvine?ref=refs/tags/v0.1.4";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    paseo = {
      url = "github:getpaseo/paseo/v0.15.4";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rea.url = "github:morluto/rea";

    nchnroutes-src = {
      url = "github:dndx/nchnroutes";
      flake = false;
    };

    china-ip-list = {
      url = "github:17mon/china_ip_list";
      flake = false;
    };

  };

  outputs = inputs@{ self, nixpkgs, nix-darwin, home-manager, sops-nix, nur, nix-openclaw, nixos-hardware, jovian-nixos, disko, nix-cachyos-kernel, llmAgents, comin, ... }:
  let
    domainVars = {
      SECRET_DOMAIN_01 = "example.invalid";
      SECRET_DOMAIN_02 = "alt.example.invalid";
    };
    tailscaleOverlay = import ./lib/tailscale-overlay.nix { inherit nixpkgs; };
    fleetPkgs = system: import nixpkgs {
      inherit system;
      overlays = [ tailscaleOverlay ];
    };
    stalwartProvider = system: (fleetPkgs system).callPackage ./packages/terraform-provider-stalwart {
      # Upstream v0.2.4 needs Go 1.26.6; the stable pin provides 1.26.5.
      buildGoModule = (fleetPkgs system).buildGoModule.override {
        go = inputs.nixpkgs-unstable.legacyPackages.${system}.go;
      };
    };
    baseOverlay = {
      nixpkgs.overlays = [ llmAgents.overlays.shared-nixpkgs tailscaleOverlay ];
    };
    nurOverlay = {
      nixpkgs.overlays = [
        nur.overlays.default
        llmAgents.overlays.shared-nixpkgs
        tailscaleOverlay
      ];
    };
    mkClerk = import ./lib/darwin/mk-clerk.nix { inherit inputs nurOverlay domainVars; };
    mkNixosHost =
      {
        system ? "x86_64-linux",
        modules,
      }:
      nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; } // domainVars;
        modules = [
          nurOverlay
          sops-nix.nixosModules.sops
          disko.nixosModules.disko
        ] ++ modules;
      };
    mkPersonalNixosHost = extraModules: nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit inputs; } // domainVars;
      modules = [
        nurOverlay
        sops-nix.nixosModules.sops
      ] ++ extraModules ++ [
        home-manager.nixosModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.extraSpecialArgs = { inherit inputs; } // domainVars;
          home-manager.users.beacon = import ./hosts/personal/common/nixos-home.nix;
        }
      ];
    };

  in
  {
    lib.mkNixosHost = mkNixosHost;
    lib.mkCodingAgentOci = import ./lib/mk-coding-agent-oci.nix;
    overlays.tailscale = tailscaleOverlay;

    nixosModules = {
      mesh-services = ./modules/common/mesh-services.nix;
      installer = ./modules/nixos/installer.nix;
      serverBase = ./hosts/server/common/configuration.nix;
      comin = ./modules/nixos/comin.nix;
      forgejo-runner = ./modules/nixos/forgejo-runner.nix;
      bootvine = ./modules/nixos/bootvine.nix;
      nwg-hello = ./modules/nixos/nwg-hello.nix;
      quickshell-greeter = ./modules/nixos/quickshell-greeter.nix;
      desktopTheme = ./modules/nixos/desktop-theme.nix;
      sunshine-nvidia = ./modules/nixos/sunshine-nvidia.nix;
      sunshine-igpu = ./modules/nixos/sunshine-igpu.nix;
      strata-inference = ./modules/nixos/strata-inference.nix;
      tailscale-transport-guard = ./modules/nixos/tailscale-transport-guard.nix;
      ospf-egress = ./modules/nixos/ospf-egress.nix;
      m920x = ./hosts/personal/fixed/m920x/configuration.nix;
      microserver-gen10plus = ./hosts/personal/fixed/microserver-gen10plus/configuration.nix;
      "ms-r1" = ./hosts/personal/fixed/ms-r1/configuration.nix;
      msi-claw = ./hosts/personal/msi-claw/configuration.nix;
      nuc9 = ./hosts/personal/nuc9/configuration.nix;
      nuc11 = ./hosts/personal/fixed/nuc11/configuration.nix;
      surface-pro-8 = ./hosts/personal/surface-pro-8/configuration.nix;
      thinkbook-plus-hybrid = ./hosts/personal/thinkbook-plus-hybrid/configuration.nix;
      thor = {
        imports = [
          { nixpkgs.overlays = [ tailscaleOverlay ]; }
          inputs.jetpack-nixos.nixosModules.default
          inputs.home-manager-thor.nixosModules.home-manager
          ./hosts/personal/fixed/thor/configuration.nix
        ];
        home-manager.extraSpecialArgs = { inherit inputs; };
      };
      "beacon-mac-mini-m4" = {
        imports = [
          inputs.aurora.inputs.apple-silicon.nixosModules.default
          inputs.aurora.nixosModules.default
          inputs.aurora.nixosModules.installed
          {
            nixpkgs.overlays = [
              inputs.aurora.inputs.apple-silicon.overlays.default
              inputs.aurora.overlays.default
              nur.overlays.default
              llmAgents.overlays.shared-nixpkgs
              tailscaleOverlay
            ];
            nix.registry.nixpkgs.flake = inputs.aurora.inputs.nixpkgs.lib.mkDefault inputs.aurora.inputs.nixpkgs;
          }
          sops-nix.nixosModules.sops
          inputs.home-manager-aurora.nixosModules.home-manager
          ./hosts/personal/fixed/beacon-mac-mini-m4/configuration.nix
        ];
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
      };
    };

    lib.beacoworksModels = import ./modules/home/beacoworks-models.nix { inherit (nixpkgs) lib; };

    homeManagerModules = {
      pi = ./modules/home/pi.nix;
      rea = ./modules/home/rea.nix;
      desktopTheme = ./modules/home/desktop-theme.nix;
    };

    darwinModules.omlx = ./modules/darwin/omlx;
    darwinModules.mesh-services = ./modules/common/mesh-services.nix;
    darwinModules.tailscale-userspace = ./modules/darwin/tailscale-userspace.nix;
    darwinModules."beacon-mac-mini-m4" = ./hosts/personal/beacon-mac-mini-m4/configuration.nix;

    # ──────────────────────────────────────────────────────────
    #  macOS (nix-darwin)
    # ──────────────────────────────────────────────────────────

    darwinConfigurations = {
      # Personal — Beacon's Mac Mini M4
      # Build: darwin-rebuild switch --flake .#beacon-mac-mini-m4
      "beacon-mac-mini-m4" = nix-darwin.lib.darwinSystem {
        system = "aarch64-darwin";
        specialArgs = { inherit inputs; } // domainVars;
        modules = [
          nurOverlay
          sops-nix.darwinModules.sops
          ./hosts/personal/beacon-mac-mini-m4/configuration.nix
        ];
      };

      # Clerks — AI assistant macOS VMs
      # Build: darwin-rebuild switch --flake .#clerk-<name>
      "clerk" = mkClerk "default";
      "clerk-technician" = mkClerk "technician";
      "clerk-secretary" = mkClerk "secretary";
    };

    # ──────────────────────────────────────────────────────────
    #  NixOS
    # ──────────────────────────────────────────────────────────

    nixosConfigurations = {
      "msi-claw" = mkPersonalNixosHost [
        jovian-nixos.nixosModules.default
        ./hosts/personal/msi-claw/configuration.nix
      ];
      "surface-pro-8" = mkPersonalNixosHost [
        disko.nixosModules.disko
        nixos-hardware.nixosModules.microsoft-surface-pro-intel
        ./hosts/personal/surface-pro-8/configuration.nix
      ];
      "thinkbook-plus-hybrid" = mkPersonalNixosHost [
        ./hosts/personal/thinkbook-plus-hybrid/configuration.nix
      ];
      "m920x" = mkPersonalNixosHost [
        disko.nixosModules.disko
        ./hosts/personal/fixed/m920x/configuration.nix
      ];
      "microserver-gen10plus" = mkPersonalNixosHost [
        disko.nixosModules.disko
        ./hosts/personal/fixed/microserver-gen10plus/configuration.nix
      ];
      "nuc11" = mkPersonalNixosHost [
        disko.nixosModules.disko
        ./hosts/personal/fixed/nuc11/configuration.nix
      ];
      "nuc9" = mkPersonalNixosHost [
        disko.nixosModules.disko
        ./hosts/personal/nuc9/configuration.nix
      ];

      # MS-R1 - ARM network router
      # Build: nixos-rebuild switch --flake .#ms-r1
      "ms-r1" = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = { inherit inputs; } // domainVars;
        modules = [
          baseOverlay
          sops-nix.nixosModules.sops
          disko.nixosModules.disko
          ./hosts/personal/fixed/ms-r1/configuration.nix
        ];
      };

      thor = inputs.nixpkgs-thor.lib.nixosSystem {
        system = "aarch64-linux";
        modules = [ self.nixosModules.thor ];
      };

      "beacon-mac-mini-m4" = inputs.aurora.inputs.nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = { inherit inputs; } // domainVars;
        modules = [
          self.nixosModules."beacon-mac-mini-m4"
          {
            home-manager.extraSpecialArgs = { inherit inputs; } // domainVars;
            home-manager.users.beacon = import ./hosts/personal/common/nixos-home.nix;
          }
        ];
      };

      # nixbuilder-0{1,2,3} — Harvester NixOS build/runner nodes (VLAN 1096)
      # Forgejo Actions runner (nix-builder:host) + local Nix builder.
      # Build: nixos-rebuild switch --flake .#nixbuilder-01
    } // builtins.listToAttrs (map
      (name: {
        inherit name;
        value = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit inputs; } // domainVars;
          modules = [
            nurOverlay
            sops-nix.nixosModules.sops
            disko.nixosModules.disko
            ./hosts/server/${name}/configuration.nix
          ];
        };
      })
      [ "nixbuilder-01" "nixbuilder-02" "nixbuilder-03" ]) // {

      # Installer ISO — minimal NixOS with CN mirrors
      # Used to bootstrap new machines from mainland China
      "installer" = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; } // domainVars;
        modules = [
          nurOverlay
          ./hosts/installer/configuration.nix
        ];
      };
    };

    # ──────────────────────────────────────────────────────────
    #  Installer ISO packages
    # ──────────────────────────────────────────────────────────

    packages.x86_64-linux =
      let
        pkgs = fleetPkgs "x86_64-linux";
        strataPkgs = import nixpkgs {
          system = "x86_64-linux";
          config.allowUnfree = true;
        };
        paseoPackages = import ./lib/paseo { inherit inputs pkgs; };
        # Single fleet-wide definition, also consumed by infra-private's
        # coding-agent image via inputs.infra.packages.x86_64-linux.talosctl.
        talosctl = pkgs.callPackage ./packages/talosctl { };
        multica-cli = pkgs.callPackage ./packages/multica-cli { };
      in {
      inherit (pkgs) tailscale;
      inherit talosctl multica-cli;
      terraform-provider-stalwart = stalwartProvider "x86_64-linux";

      # Direct aliases let the observability harness resolve each tool through
      # this repository's flake.lock without constructing an unpinned
      # `nix-shell -I nixpkgs=flake:nixpkgs` environment.
      observability-promtool = pkgs.prometheus.cli;
      observability-prometheus = pkgs.prometheus;
      observability-alertmanager = pkgs.prometheus-alertmanager;
      observability-victoriametrics = pkgs.victoriametrics;
      observability-vmagent = pkgs.vmagent;
      observability-kubectl = pkgs.kubectl;
      observability-helm = pkgs.kubernetes-helm;
      observability-python = pkgs.python3;
      observability-pyyaml = pkgs.python3Packages.pyyaml;

      # nix build .#installer-iso
      installer-iso = self.nixosConfigurations.installer.config.system.build.isoImage;

      gh-proxy = pkgs.callPackage ./packages/gh-proxy { };

      nchnroutes = pkgs.callPackage ./packages/nchnroutes {
        source = inputs.nchnroutes-src;
        chinaIpList = inputs.china-ip-list;
      };

      strata-runtime = strataPkgs.callPackage ./packages/strata/runtime.nix { };
      strata-engine = strataPkgs.callPackage ./packages/strata/engine.nix { };

      # v0.6.0's go.mod requires go >= 1.26.6, but this flake's nixos-26.05
      # pin provides go 1.26.5. Build with the unstable toolchain instead.
      multica-backend-oci = pkgs.callPackage ./packages/multica-backend {
        buildGoModule = pkgs.buildGoModule.override {
          go = inputs.nixpkgs-unstable.legacyPackages.x86_64-linux.go;
        };
      };

      # Coder v2.36.5 targets Go 1.26 and vendors a Tailscale fork whose
      # tstime/mono linkname to runtime.nanotime1 is rejected by Go 1.27.
      coder-server-oci = pkgs.callPackage ./packages/coder-server {
        buildGoModule = pkgs.buildGo126Module;
        pnpm_10 = inputs.nixpkgs-unstable.legacyPackages.x86_64-linux.pnpm_10;
      };

      openstatus-private-probe-oci = pkgs.callPackage ./packages/openstatus-private-probe { };

      # Forgejo runner + Nix image for the Wanxiang nix-collector (see
      # docs/infra-ops/nix-collector-build-split.md).
      forgejo-runner-nix-oci = pkgs.callPackage ./packages/forgejo-runner-nix { };

      paseo = paseoPackages.paseo;

      paseo-desktop = paseoPackages.desktop;

      # Coder workspace base image (`nix build .#coding-agent-oci`).
      coding-agent-oci = self.lib.mkCodingAgentOci {
        inherit inputs talosctl domainVars;
        pkgs = import nixpkgs {
          system = "x86_64-linux";
          config.allowUnfree = true;
          overlays = [ llmAgents.overlays.shared-nixpkgs tailscaleOverlay ];
        };
      };

      # ── Common NixOS closure (CI cache warming) ───────────────
      # Minimal NixOS system with all shared modules but no hardware-
      # specific config.  Built first in CI and pushed to Attic so that
      # subsequent per-host builds hit the binary cache for the bulk of
      # their closure.
      common-nixos-closure =
        (nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit inputs; } // domainVars;
          modules = [
            nurOverlay
            sops-nix.nixosModules.sops
            ./hosts/personal/common/nixos-configuration.nix
            ./modules/nixos/hyprland.nix
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = { inherit inputs; } // domainVars;
              home-manager.users.beacon = import ./hosts/personal/common/nixos-home.nix;
            }
            # Minimal stubs so this evaluates without real hardware
            ({ lib, ... }: {
              networking.hostName = "common-closure";
              fileSystems."/" = { device = "/dev/null"; fsType = "tmpfs"; };
              boot.loader.grub.enable = false;
              system.stateVersion = lib.mkForce "25.05";
            })
          ];
        }).config.system.build.toplevel;

      };

    checks.x86_64-linux.pi-exec-smoke =
      let
        pkgs = import nixpkgs { system = "x86_64-linux"; };
      in
      pkgs.callPackage ./modules/home/pi-exec/tests {
        inherit (inputs.pi-nixpkgs.legacyPackages.x86_64-linux) pi-coding-agent;
      };

    # Keep the pinned talosctl client exactly in step with the fleet Talos
    # version. `wanxiang/talos/talenv.yaml` is bumped by Renovate on node
    # upgrades; without this check the Nix package version and its four
    # platform hashes would silently drift (BEACO-140).
    checks.x86_64-linux.talosctl-version-sync =
      let
        pkgs = fleetPkgs "x86_64-linux";
      in
      pkgs.runCommand "talosctl-version-sync" {
        nativeBuildInputs = with pkgs; [ gnugrep gnused ];
        talenv = ./wanxiang/talos/talenv.yaml;
        expected = "v${self.packages.x86_64-linux.talosctl.version}";
      } ''
        actual="$(grep -E '^[[:space:]]*talosVersion:' "$talenv" | head -n1 | sed -E 's/^[^:]*:[[:space:]]*//' | tr -d '[:space:]')"
        if [ "$actual" != "$expected" ]; then
          echo "talosctl-version-sync: package $expected != talenv.yaml talosVersion $actual" >&2
          exit 1
        fi
        echo "talosctl-version-sync OK: $expected" > "$out"
      '';

    # Keep the pinned multica CLI in step with the Wanxiang Multica Helm chart.
    checks.x86_64-linux.multica-cli-version-sync =
      let
        pkgs = fleetPkgs "x86_64-linux";
      in
      pkgs.runCommand "multica-cli-version-sync" {
        nativeBuildInputs = with pkgs; [ gnugrep gnused ];
        ocirepo = ./wanxiang/kubernetes/apps/development/multica/app/ocirepository.yaml;
        expected = self.packages.x86_64-linux.multica-cli.version;
      } ''
        actual="$(grep -E '^[[:space:]]*tag:' "$ocirepo" | head -n1 | sed -E 's/^[^:]*:[[:space:]]*//' | tr -d '[:space:]')"
        if [ "$actual" != "$expected" ]; then
          echo "multica-cli-version-sync: package $expected != multica ocirepository tag $actual" >&2
          exit 1
        fi
        echo "multica-cli-version-sync OK: $expected" > "$out"
      '';

    packages.aarch64-linux = {
      inherit (fleetPkgs "aarch64-linux") tailscale;

      terraform-provider-stalwart = stalwartProvider "aarch64-linux";

      talosctl = (fleetPkgs "aarch64-linux").callPackage ./packages/talosctl { };
      multica-cli = (fleetPkgs "aarch64-linux").callPackage ./packages/multica-cli { };

      r8127-mac-diagnostics =
        self.nixosConfigurations.thor.config.boot.kernelPackages.callPackage ./packages/r8127 {
          macDiagnostics = true;
        };
      common-nixos-closure =
        (nixpkgs.lib.nixosSystem {
          system = "aarch64-linux";
          specialArgs = { inherit inputs; } // domainVars;
          modules = [
            { nixpkgs.overlays = [ tailscaleOverlay ]; }
            ./modules/common/nix.nix
            ./modules/common/packages.nix
            ({ lib, ... }: {
              networking.hostName = "common-aarch64-linux-closure";
              fileSystems."/" = { device = "/dev/null"; fsType = "tmpfs"; };
              boot.loader.grub.enable = false;
              system.stateVersion = lib.mkForce "25.05";
            })
          ];
        }).config.system.build.toplevel;

    };

    packages.aarch64-darwin.tailscale = (fleetPkgs "aarch64-darwin").tailscale;
    packages.aarch64-darwin.omlx = (fleetPkgs "aarch64-darwin").callPackage ./packages/omlx { };
    packages.aarch64-darwin.talosctl = (fleetPkgs "aarch64-darwin").callPackage ./packages/talosctl { };
    packages.aarch64-darwin.multica-cli = (fleetPkgs "aarch64-darwin").callPackage ./packages/multica-cli { };
    packages.aarch64-darwin.terraform-provider-stalwart = stalwartProvider "aarch64-darwin";
  };
}
