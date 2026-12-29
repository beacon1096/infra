# Structured per-device agent documentation and global context generator.
{
  config,
  lib,
  osConfig ? { },
  pkgs,
  ...
}:

let
  cfg = config.beacoworks.agent;
  nixosRelease = lib.attrByPath [ "system" "nixos" "release" ] null osConfig;
  isNixOS = nixosRelease != null;
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
  defaultRuntimeKind =
    if isNixOS then
      "nixos"
    else if isDarwin then
      "darwin"
    else
      "coder-oci";

  rawHostName = lib.attrByPath [ "networking" "hostName" ] null osConfig;
  hostName =
    if cfg.runtimeKind == "coder-oci" then
      "coder-workspace"
    else if rawHostName != null && rawHostName != "" then
      rawHostName
    else
      "unknown";

  platformLabel =
    if cfg.runtimeKind == "nixos" then
      "NixOS ${if nixosRelease != null then nixosRelease else "unknown"} (${pkgs.stdenv.hostPlatform.system})"
    else if cfg.runtimeKind == "darwin" then
      "nix-darwin (${pkgs.stdenv.hostPlatform.system})"
    else
      "Coder OCI container (${pkgs.stdenv.hostPlatform.system})";

  deviceSummary = lib.attrByPath [ "beacoworks" "agentHost" "deviceSummary" ] "" osConfig;
  humanAttended = lib.attrByPath [ "beacoworks" "agentHost" "humanAttended" ] false osConfig;
  hostExtraDeviceNotes = lib.attrByPath [ "beacoworks" "agentHost" "extraDeviceNotes" ] "" osConfig;
  combinedDeviceNotes = lib.concatStringsSep "\n\n" (
    builtins.filter (s: s != "") [
      hostExtraDeviceNotes
      cfg.extraDeviceNotes
    ]
  );

  hasTpmSsh = config.systemd.user.services ? ssh-tpm-agent;
  tpmSopsKeyFile =
    let
      envPath = lib.attrByPath [ "environment" "variables" "SOPS_AGE_KEY_FILE" ] null osConfig;
      sopsAgePath = lib.attrByPath [ "sops" "age" "keyFile" ] null osConfig;
    in
    if builtins.isString envPath && envPath != "" then
      envPath
    else if builtins.isString sopsAgePath && lib.hasInfix "tpm" sopsAgePath then
      sopsAgePath
    else if lib.attrByPath [ "security" "tpm2" "enable" ] false osConfig then
      "/var/lib/sops-nix/age-plugin-tpm.txt"
    else
      null;

  hasYubiKeySupport =
    humanAttended
    && cfg.runtimeKind != "coder-oci"
    && (
      (lib.attrByPath [ "security" "pam" "u2f" "enable" ] false osConfig)
      || (lib.attrByPath [ "services" "pcscd" "enable" ] false osConfig)
      || (config.services.gpg-agent.enable or false)
    );

  hasPersonalForgejoPat = lib.hasAttrByPath [ "sops" "secrets" "personal/forgejo/token" ] osConfig;
  hasDistributedBuilds = lib.attrByPath [ "nix" "distributedBuilds" ] false osConfig;
  mcpServerNames = builtins.sort builtins.lessThan (
    builtins.attrNames (lib.attrByPath [ "programs" "mcp" "servers" ] { } config)
  );

  agentRules = ../../rules/AGENTS.md;
  agentRoleFile = ../../rules/roles/${cfg.role}.md;

  toolNames = builtins.sort builtins.lessThan (builtins.attrNames cfg.tools);
  categoryOrder = [
    "forge"
    "ops"
    "agent"
    "security"
    "docs"
    "reverse-engineering"
  ];
  categoryTitles = {
    forge = "Git / Forge";
    ops = "Cluster / Infra Ops";
    agent = "Agent & Workflow";
    security = "Secrets & Auth";
    docs = "Docs & Office";
    reverse-engineering = "Reverse Engineering";
  };

  renderToolDoc =
    name:
    let
      t = cfg.tools.${name};
    in
    ''
      # `${t.command}`

      - Category: ${categoryTitles.${t.category}}
      - Purpose: ${t.description}
      ${lib.optionalString (t.authCheck != null) "- Auth check: `${t.authCheck}`\n"}- Help: `${t.command} --help`
      ${lib.optionalString (t.notes != "") ("\n" + t.notes)}
    '';

  toolDocEntries = map (
    name:
    let
      t = cfg.tools.${name};
    in
    {
      name = "tools/${t.command}.md";
      path = pkgs.writeText "agent-tool-${t.command}.md" (renderToolDoc name);
    }
  ) toolNames;

  toolsSummary = lib.concatStringsSep ", " (map (n: "`${cfg.tools.${n}.command}`") toolNames);

  sshCheckCmd = if hasTpmSsh then "show-ssh-agent" else "ssh-add -L";

  authSummaryLines =
    lib.optional hasPersonalForgejoPat "- Forgejo (`forgejo.beaco.works`): `tea` login `forgejo` is declaratively configured via SOPS PAT (`tea login list`)."
    ++ lib.optional (cfg.runtimeKind == "coder-oci") "- Forgejo / GitHub / Cluster credentials: mounted per workspace at startup; verify with `tea login list`, `gh auth status`, and `~/.agents/docs/runtime.md`."
    ++ lib.optional hasTpmSsh "- TPM SSH: `ssh-tpm-agent` is configured on this host (`show-ssh-agent`; switch sockets with `use-gpg-ssh-agent` / `use-tpm-ssh-agent`)."
    ++ lib.optional (tpmSopsKeyFile != null) "- TPM SOPS: `age-plugin-tpm` identity expected at `${tpmSopsKeyFile}`."
    ++ lib.optional hasYubiKeySupport "- YubiKey / Human desktop (`beacon1096`): hardware YubiKey may be plugged in; GPG signing, YubiKey SSH, or U2F prompts may wait for physical touch. Check presence dynamically (`gpg --card-status`, `${sshCheckCmd}`) rather than assuming it is inserted.";

  indexDoc = ''
    # Beacoworks Agent Runtime Docs

    Canonical path: `/etc/beacoworks/agent/` (user mirror: `~/.agents/docs/`).

    - [device.md](device.md): host or container identity, Nix/unstable commands, TPM/YubiKey hardware auth, and dynamic checks.
    - `tools/`: one file per installed CLI (`ls /etc/beacoworks/agent/tools/` to see available commands; read `tools/<cmd>.md` on demand).
    - [role.md](role.md): runtime identity and privilege boundaries (`${cfg.role}`).
    ${lib.optionalString (cfg.runtimeKind == "coder-oci") "- [runtime.md](runtime.md): per-workspace credentials, git identity, and mounted secrets generated at container boot."}
  '';

  deviceDoc = ''
    # Device & Runtime Profile

    - Host / Runtime: `${hostName}`
    - Platform: `${platformLabel}`
    - Role: `${cfg.role}`
    ${lib.optionalString (deviceSummary != "") "- Summary: ${deviceSummary}\n"}- Human-attended: `${lib.boolToString humanAttended}`
    - Nix distributed builds: `${lib.boolToString hasDistributedBuilds}`
    - Nix sandbox: ${if cfg.runtimeKind == "coder-oci" then "`false` (interactive eval only; do not run full NixOS/darwin PR closure builds here)" else "check with `nix config show sandbox`"}
    ${lib.optionalString (mcpServerNames != [ ]) "- Configured MCP servers: ${lib.concatStringsSep ", " (map (m: "`${m}`") mcpServerNames)} (verify which ones are exposed by the active CLI before calling)"}

    ## Ad-hoc Nix Packages

    Do not edit the flake for one-off tools. Pull missing tools directly with Nix:

    - Pinned channel: `nix shell nixpkgs#<pkg> --command <cmd>` or `nix-shell -p <pkg> --run '<cmd>'`
    - Latest unstable: `nix shell nixpkgs-unstable#<pkg> --command <cmd>` (fallback if registry lacks alias: `nix shell nixpkgs/nixpkgs-unstable#<pkg> --command <cmd>`)

    ## Hardware & Credentials

    ${if authSummaryLines != [ ] then lib.concatStringsSep "\n" authSummaryLines else "- No host-level TPM or YubiKey hardware auth declared in this profile."}

    ## Dynamic Checks

    Config tells you what is supported, not live runtime state. Check before assuming:

    - SSH keys in active agent: `${sshCheckCmd}`
    - Forgejo CLI auth: `tea login list`
    - GitHub CLI auth: `gh auth status`
    ${lib.optionalString hasYubiKeySupport "- YubiKey presence: `gpg --card-status`"}
    ${lib.optionalString (combinedDeviceNotes != "") ("\n" + combinedDeviceNotes)}
  '';

  docsPackage = pkgs.linkFarm "beacoworks-agent-docs-${hostName}-${cfg.role}" (
    [
      {
        name = "INDEX.md";
        path = pkgs.writeText "agent-docs-index.md" indexDoc;
      }
      {
        name = "device.md";
        path = pkgs.writeText "agent-docs-device.md" deviceDoc;
      }
      {
        name = "role.md";
        path = agentRoleFile;
      }
    ]
    ++ toolDocEntries
  );

  machineSummaryBlock = ''
    ## Current Machine & Preinstalled Tools

    - Host: `${hostName}` | Platform: `${platformLabel}` | Role: `${cfg.role}`
    ${lib.optionalString (deviceSummary != "") "- Machine: ${deviceSummary}\n"}- Installed CLIs: ${toolsSummary}
    ${lib.concatStringsSep "\n" authSummaryLines}
    - Full device, tool, and dynamic check docs: `/etc/beacoworks/agent/INDEX.md` (user mirror `~/.agents/docs/INDEX.md`).${lib.optionalString (cfg.runtimeKind == "coder-oci") " Workspace runtime mounts: `~/.agents/docs/runtime.md`."}
  '';

  contextText =
    builtins.readFile agentRules
    + "\n"
    + machineSummaryBlock
    + "\n"
    + builtins.readFile agentRoleFile;

  contextFile = builtins.toFile "agent-context-${hostName}-${cfg.role}.md" contextText;
in
{
  imports = [
    ./agent-role.nix
  ];

  options.beacoworks.agent = {
    runtimeKind = lib.mkOption {
      type = lib.types.enum [
        "nixos"
        "darwin"
        "coder-oci"
      ];
      default = defaultRuntimeKind;
      description = "Runtime environment class used to render agent documentation.";
    };

    tools = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            options = {
              command = lib.mkOption {
                type = lib.types.str;
                default = name;
                description = "Executable name invoked by the agent.";
              };
              package = lib.mkOption {
                type = lib.types.nullOr lib.types.package;
                default = null;
                description = "Optional Nix package installed into home.packages.";
              };
              category = lib.mkOption {
                type = lib.types.enum categoryOrder;
                default = "ops";
                description = "Category label rendered in tools/<command>.md.";
              };
              description = lib.mkOption {
                type = lib.types.str;
                description = "Short description of when to use this tool.";
              };
              authCheck = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Optional command to verify runtime authentication.";
              };
              notes = lib.mkOption {
                type = lib.types.lines;
                default = "";
                description = "Optional usage notes appended to tools/<command>.md.";
              };
            };
          }
        )
      );
      default = { };
      description = "Structured CLI inventory used to install packages and generate tools/<command>.md.";
    };

    extraDeviceNotes = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Additional host or container notes appended to device.md.";
    };

    docsPackage = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      description = "Generated linkFarm containing INDEX.md, device.md, role.md, and tools/*.md.";
    };

    contextText = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      internal = true;
      description = "Combined global AGENTS.md, generated machine summary, and role rules.";
    };

    contextFile = lib.mkOption {
      type = lib.types.path;
      readOnly = true;
      internal = true;
      description = "Nix store file containing contextText.";
    };
  };

  config = {
    beacoworks.agent = {
      inherit docsPackage contextText contextFile;
    };

    home.packages = builtins.filter (p: p != null) (map (t: t.package) (builtins.attrValues cfg.tools));

    home.file = {
      ".agents/docs/INDEX.md".source = "${docsPackage}/INDEX.md";
      ".agents/docs/device.md".source = "${docsPackage}/device.md";
      ".agents/docs/tools".source = "${docsPackage}/tools";
      ".agents/docs/role.md".source = "${docsPackage}/role.md";
    };
  };
}
