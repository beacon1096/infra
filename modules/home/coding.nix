# Coding and AI tools for Beacon's full desktop Home Manager profile.
{ pkgs
, lib
, inputs
, config
, ...
}:

let
  unstablePkgs = import inputs.nixpkgs-unstable {
    system = pkgs.stdenv.hostPlatform.system;
    config = pkgs.config;
  };

  paseoDesktop = (import ../../lib/paseo { inherit inputs pkgs; }).desktop;

  antigravityCli = pkgs.writeShellScriptBin "antigravity-cli" ''
    exec ${lib.getExe unstablePkgs.antigravity-cli} "$@"
  '';
in
{
  imports = [
    ./coding-agent.nix
  ];

  home.sessionVariables.CODER_SSH_CONFIG_FILE = "${config.home.homeDirectory}/.ssh/config.d/coder";

  programs.ssh.settings."coder-vscode.*".UserKnownHostsFile = "/dev/null";

  beacoworks.agent.tools.coder = {
    package = unstablePkgs.coder;
    category = "ops";
    description = "Coder workspace CLI for SSH, workspace lifecycle, and templates.";
  };

  home.packages =
    with pkgs;
    [
      unstablePkgs.opencode-desktop
    ]
    ++ lib.optionals pkgs.stdenv.isLinux [
      paseoDesktop
      warp-terminal
      writedisk
      bambu-studio
      orca-slicer
      unstablePkgs.antigravity-ide-fhs
      antigravityCli
    ]
    ++ lib.optionals (pkgs.stdenv.isLinux && pkgs.stdenv.hostPlatform.isx86_64) [
      usbimager
      woeusb
      unetbootin
      bootiso
    ]
    ++ lib.optionals pkgs.stdenv.isDarwin [
      unstablePkgs.antigravity-ide
    ];
}
