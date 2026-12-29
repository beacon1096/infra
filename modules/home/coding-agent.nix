# Headless coding-agent tools shared by local shells and Coder workspaces.
{ inputs
, config
, pkgs
, lib
, osConfig
, ...
}:

let
  unstablePkgs = import inputs.nixpkgs-unstable {
    system = pkgs.stdenv.hostPlatform.system;
    config = pkgs.config;
    overlays = [ inputs.llmAgents.overlays.shared-nixpkgs ];
  };
  agentContextText = config.beacoworks.agent.contextText;
  agentContextFile = config.beacoworks.agent.contextFile;
  cursorGlobalSkillText = ''
    ---
    name: beacoworks-agent
    description: Beacoworks global agent rules, host summary, and runtime identity.
    alwaysApply: true
    ---

    ${agentContextText}
  '';
  modelCredential = name: env:
    let
      path = osConfig.sops.secrets."personal/beacoworks-models/${name}".path or null;
    in
    if path != null then "{file:${path}}" else "{env:${env}}";
  inherit (import ./beacoworks-models.nix { inherit lib; }) beacoworksModels piModels;
  multicaCli = pkgs.callPackage ../../packages/multica-cli { };
  kdocsCliVersion = "2.5.17";
  kdocsCliTargets = {
    x86_64-linux = {
      platform = "linux-amd64";
      hash = "sha256-agmVuZiYGlEeEmgUTyFO6XiCreM13uKw8yyUzkZt/nM=";
    };
    aarch64-linux = {
      platform = "linux-arm64";
      hash = "sha256-PdiUsUtWEezCtMw88TQ9nY848UIIl1xT+e8vgSjDzZY=";
    };
    x86_64-darwin = {
      platform = "darwin-amd64";
      hash = "sha256-IYKqh/PAU0QqGvP91z0Nfb3fqOsonL6GrdsdMwwF2Qg=";
    };
    aarch64-darwin = {
      platform = "darwin-arm64";
      hash = "sha256-rB3ipTv8PhjLUr6mrtk4SPn3Wv9kJ9OzXBeAkEHNxek=";
    };
  };
  kdocsCliTarget =
    kdocsCliTargets.${pkgs.stdenv.hostPlatform.system}
      or (throw "kdocs-cli: unsupported platform ${pkgs.stdenv.hostPlatform.system}");
  kdocsCli = pkgs.stdenvNoCC.mkDerivation {
    pname = "kdocs-cli";
    version = kdocsCliVersion;
    src = pkgs.fetchurl {
      url = "https://wpsai.wpscdn.cn/skillhub/pro/v${kdocsCliVersion}/releases/kdocs-cli-${kdocsCliVersion}-${kdocsCliTarget.platform}.tar.gz";
      inherit (kdocsCliTarget) hash;
    };
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      tar xzf $src
      install -Dm755 kdocs-cli $out/bin/kdocs-cli
      printf kdocs > $out/bin/.source
      runHook postInstall
    '';
  };
  kdocsSkillZip = pkgs.fetchurl {
    url = "https://wpsai.wpscdn.cn/skillhub/pro/v${kdocsCliVersion}/kdocs.zip";
    hash = "sha256-opHHk4ymWLEiO1rNGD8z5kpO17EsVYvx4Koq7SnKZLQ=";
  };
  kdocsSkill =
    pkgs.runCommand "kdocs-skill-${kdocsCliVersion}"
      {
        nativeBuildInputs = [ pkgs.unzip ];
      }
      ''
        mkdir -p "$out"
        unzip -q "${kdocsSkillZip}" -d "$TMPDIR" || [ "$?" -eq 1 ]
        cp -R "$TMPDIR/kdocs/." "$out/"
      '';
  agentSkills = {
    kdocs = kdocsSkill;
  };
  pstackSrc = pkgs.callPackage ./pstack/source.nix { };
  opencodePstack = pkgs.callPackage ./opencode-pstack/package.nix { };
in
{
  imports = [
    inputs.codex-desktop-linux.homeManagerModules.default
    ./agent-docs.nix
    ./mcp.nix
    ./pi.nix
    ./rea.nix
  ];

  beacon.rea.enable = lib.mkDefault true;

  beacon.pi = {
    enable = true;
    models = piModels;
    modelBaseURL = "https://models.beaco.works/v1";
    rulesFile = agentContextFile;
    searchBaseURL = "https://search.beaco.works";
    skills = {
      pstack = "${pstackSrc}/skills";
    };
  };

  home.file = {
    ".agents/pstack-models.md".source = ./pstack/models.md;
    ".config/opencode/pstack-models.md".source = ./pstack/models.md;
    ".gemini/config/plugins/pstack".source = pstackSrc;
    ".codex/skills/pstack".source = "${pstackSrc}/skills";
    ".gemini/config/plugins/beacoworks-agent/plugin.json".text = builtins.toJSON {
      name = "beacoworks-agent";
    };
    ".gemini/config/plugins/beacoworks-agent/rules/AGENTS.md".source = agentContextFile;
    ".cursor/skills/beacoworks-agent/SKILL.md".text = cursorGlobalSkillText;
  };

  beacoworks.agent.tools = {
    tea = {
      package = unstablePkgs.tea;
      category = "forge";
      description = "Forgejo CLI for issues, PRs, reviews, and repos on forgejo.beaco.works.";
      authCheck = "tea login list";
      notes = ''
        Default login name is `forgejo` (`https://forgejo.beaco.works`). Prefer `tea` and ordinary `git` over web scraping or GitHub skills for Forgejo remotes.
      '';
    };
    gh = {
      package = unstablePkgs.gh;
      category = "forge";
      description = "GitHub CLI for repos, issues, PRs, releases, and API queries.";
      authCheck = "gh auth status";
      notes = ''
        Prefer `gh repo view`, `gh pr view`, `gh issue view`, or `gh api` over fetching GitHub HTML pages.
      '';
    };
    multica = {
      package = multicaCli;
      category = "agent";
      description = "Multica issue, comment, and workflow CLI.";
      authCheck = "multica auth status";
    };
    kdocs-cli = {
      package = kdocsCli;
      category = "docs";
      description = "WPS / KDocs CLI paired with the kdocs skill.";
    };
    sops = {
      package = unstablePkgs.sops;
      category = "security";
      description = "Decrypt and edit SOPS-encrypted secrets.";
    };
    spec-kit = {
      command = "specify";
      package = unstablePkgs.spec-kit;
      category = "agent";
      description = "Spec-Kit workflow CLI.";
    };
    openspec = {
      package = unstablePkgs.openspec;
      category = "agent";
      description = "OpenSpec workflow CLI.";
    };
    antigravity-cli = {
      package = unstablePkgs.antigravity-cli;
      category = "agent";
      description = "Antigravity CLI agent runtime.";
    };
    cursor-agent = {
      package = unstablePkgs.llm-agents.cursor-agent;
      category = "agent";
      description = "Cursor headless CLI agent (MCP config at ~/.cursor/mcp.json).";
    };
    rea = lib.mkIf (config.beacon.rea.enable && pkgs.stdenv.hostPlatform.isLinux && config.beacon.rea.package != null) {
      category = "reverse-engineering";
      description = "Reverse Engineer Anything CLI/MCP (wrappers: rea-pi, rea-opencode; bundles ghidra, rizin, gdb, binwalk, jadx, tshark, mitmproxy).";
    };
  };

  programs.claude-code = {
    enable = true;
    package = unstablePkgs.claude-code;
    context = agentContextText;
    skills = agentSkills;
  };

  programs.codex = {
    enable = true;
    package = unstablePkgs.codex;
    context = agentContextText;
    skills = agentSkills;
  };

  programs.codexDesktopLinux = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    enable = false;
    cliPackage = unstablePkgs.codex;
  };

  programs.opencode = {
    enable = true;
    package = unstablePkgs.opencode;
    context = agentContextText;
    enableMcpIntegration = true;
    skills = agentSkills;
    web = {
      enable = true;
      environmentFile = "/run/secrets/rendered/opencode-web.env";
      extraArgs = [
        "--hostname"
        "0.0.0.0"
        "--port"
        "4096"
      ];
    };
    settings = {
      compaction.auto = true;
      plugin = [
        "@warp-dot-dev/opencode-warp"
        "${opencodePstack}/lib/node_modules/pstack"
      ];
      permission = "allow";
      disabled_providers = [
        "zen"
        "opencode"
      ];
      provider = {
        beacoworks = {
          name = "Beacoworks";
          npm = "@ai-sdk/openai-compatible";
          options = {
            baseURL = modelCredential "api_base" "BEACOWORKS_MODELS_API_BASE";
            apiKey = modelCredential "api_key" "BEACOWORKS_MODELS_API_KEY";
          };
          models = beacoworksModels;
        };
      };
    };
  };

  home.packages =
    with unstablePkgs;
    [
      claude-code-router
      findutils
      openssl
    ]
    ++ lib.optionals (unstablePkgs ? happy-coder) [
      unstablePkgs.happy-coder
    ];
}
